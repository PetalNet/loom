// Copyright 2023 The Matrix.org Foundation C.I.C.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

use std::time::Duration;

use bytes::Bytes;
use bytesize::ByteSize;
use eyeball::SharedObservable;
use gloo_timers::future::sleep;
use ruma::api::{IncomingResponse, IncomingResponseExt as _, error::FromHttpResponseError};
use tracing::warn;

use super::{HttpClient, TransmissionProgress, response_to_http_response};
use crate::{
    config::RequestConfig,
    error::{HttpError, RetryKind},
};

// Loom: bound wasm retries so transient 5xx/network hiccups recover without
// blocking a tab indefinitely when offline or when a server stays down.
const DEFAULT_MAX_RETRIES: usize = 3;
const MIN_RETRY_DELAY: Duration = Duration::from_millis(500);
const DEFAULT_MAX_RETRY_DELAY: Duration = Duration::from_secs(10);
const DEFAULT_TOTAL_RETRY_BUDGET: Duration = Duration::from_secs(30);
const MAX_JS_TIMEOUT_MS: u64 = i32::MAX as u64;

impl HttpClient {
    pub(super) async fn send_request<R>(
        &self,
        request: http::Request<Bytes>,
        config: RequestConfig,
        _send_progress: SharedObservable<TransmissionProgress>,
    ) -> Result<R, HttpError>
    where
        R: IncomingResponse,
        HttpError: From<FromHttpResponseError<R::EndpointError>>,
    {
        // Loom: honor config.timeout (via reqwest's wasm AbortController +
        // setTimeout AbortGuard) and add bounded retries on transient errors.
        let max_retries = config.retry_limit.map_or(DEFAULT_MAX_RETRIES, |n| n.saturating_sub(1));
        let has_retry_limit = config.retry_limit.is_some();
        let max_delay = config.max_retry_time.unwrap_or(DEFAULT_MAX_RETRY_DELAY);
        let total_budget = DEFAULT_TOTAL_RETRY_BUDGET.max(max_delay);
        let started = ruma::time::Instant::now();
        let mut backoff = MIN_RETRY_DELAY;
        let mut attempt: usize = 0;

        loop {
            attempt += 1;
            tracing::debug!(attempt, "Sending request");

            let mut req = reqwest::Request::try_from(request.clone())?;
            if let Some(timeout) = config.timeout {
                let capped = timeout.min(Duration::from_millis(MAX_JS_TIMEOUT_MS));
                *req.timeout_mut() = Some(capped);
            }

            let before = ruma::time::Instant::now();

            let result: Result<R, HttpError> = async {
                let response = response_to_http_response(self.inner.execute(req).await?).await?;

                let request_duration = ruma::time::Instant::now().saturating_duration_since(before);
                let status_code = response.status();
                let response_size = ByteSize(response.body().len().try_into().unwrap_or(u64::MAX));

                tracing::Span::current()
                    .record("status", status_code.as_u16())
                    .record("response_size", response_size.display().si_short().to_string())
                    .record("request_duration", tracing::field::debug(request_duration));

                let (parts, body) = response.into_parts();
                let response: http::Response<&[u8]> = http::Response::from_parts(parts, &body);
                Ok(R::try_from_http_response(response)?)
            }
            .await;

            match result {
                Ok(ok) => return Ok(ok),
                Err(err) => {
                    if attempt > max_retries {
                        return Err(err);
                    }
                    let delay = match err.retry_kind() {
                        RetryKind::Transient { retry_after } => {
                            Some(retry_after.unwrap_or(backoff).min(max_delay))
                        }
                        RetryKind::NetworkFailure if has_retry_limit => {
                            Some(backoff.min(max_delay))
                        }
                        RetryKind::NetworkFailure | RetryKind::Permanent => None,
                    };
                    let Some(delay) = delay else {
                        return Err(err);
                    };
                    let elapsed = ruma::time::Instant::now().saturating_duration_since(started);
                    if elapsed.saturating_add(delay) > total_budget {
                        return Err(err);
                    }
                    warn!("Error {err:?} received, will retry in {delay:?}");
                    sleep(delay).await;
                    backoff = backoff.saturating_mul(2).min(max_delay);
                }
            }
        }
    }
}
