//! A photo as it is uploaded for a room or a profile: the picture, without
//! what the camera or an editor wrote beside it.
//!
//! A room's or a person's photo is plain media every member's server keeps,
//! so a location, a device name or a comment in the file would go to all of
//! them. Nothing here decodes the picture: the file's own structure is
//! walked and the metadata blocks are left out. A file that can't be walked
//! is refused, never sent as it came.

use anyhow::{Result, bail, ensure};

use crate::account::image_type;

const PNG: &[u8] = b"\x89PNG\r\n\x1a\n";

/// A PNG or JPEG photo with its metadata taken out, and its type.
///
/// Both formats are kept by allowlist: what is not known to be needed to
/// draw the picture is left out, so a block nobody has heard of can't carry
/// anything through.
///
/// A JPEG keeps its tables, frames and scans, and of the application
/// blocks only two, each checked to be what it says: the JFIF header
/// (rewritten to its fixed fields with no thumbnail, since a thumbnail can
/// be an older, uncropped picture) and Adobe's 12-byte colour transform,
/// without which some pictures decode in the wrong colours. EXIF, XMP,
/// IPTC, JFXX, every other application block, comments and anything after
/// the end of the image go.
/// Which way up the picture is, is the one thing taken from EXIF, and it
/// is written as a new block holding that tag alone: nothing of the
/// original block (its thumbnail, maker notes, place) is copied.
///
/// Neither format keeps an ICC colour profile (`ICC_PROFILE` in a JPEG,
/// `iCCP` in a PNG): it can name the camera or monitor, down to its serial
/// number, and hold private tags. A photo in a wide colour space is then
/// drawn as sRGB, so its colours can look slightly different.
///
/// A PNG keeps `IHDR`, `PLTE`, `IDAT`, `IEND` and the chunks that say how
/// to draw them, at the size the format gives them: `tRNS`, `gAMA`,
/// `cHRM`, `sRGB`, `sBIT`, `cICP`, `bKGD`, `pHYs`. Every other ancillary
/// chunk goes, and so does anything after `IEND`. That includes animation
/// (`acTL`, `fcTL`, `fdAT`): a room's photo is drawn still, and frames
/// nobody sees are a place to hide a picture. A critical chunk that isn't
/// one of the four is refused: the picture can't be drawn without it, and
/// it can't be vouched for.
pub(crate) fn without_metadata(bytes: &[u8]) -> Result<(mime::Mime, Vec<u8>)> {
    let kind = image_type(bytes)?;
    let clean = if kind == mime::IMAGE_PNG {
        png(bytes)?
    } else {
        jpeg(bytes)?
    };
    Ok((kind, clean))
}

fn png(bytes: &[u8]) -> Result<Vec<u8>> {
    let mut out = Vec::with_capacity(bytes.len());
    out.extend_from_slice(PNG);
    let mut at = PNG.len();
    let mut first = true;
    loop {
        // Length, type, data, checksum.
        let Some(head) = bytes.get(at..at + 8) else {
            bail!("That PNG is cut short");
        };
        let length = u32::from_be_bytes([head[0], head[1], head[2], head[3]]) as usize;
        let kind = &head[4..8];
        let end = at
            .checked_add(12)
            .and_then(|n| n.checked_add(length))
            .filter(|end| *end <= bytes.len());
        let Some(end) = end else {
            bail!("That PNG is cut short");
        };
        ensure!(!first || kind == b"IHDR", "That is not a PNG picture");
        first = false;
        // The chunks drawn with, each only at the size the format gives it.
        let drawn = match kind {
            b"IHDR" => {
                ensure!(length == 13, "That is not a PNG picture");
                true
            }
            b"IEND" => {
                ensure!(length == 0, "That is not a PNG picture");
                true
            }
            b"PLTE" | b"IDAT" => true,
            b"tRNS" => length <= 256,
            b"gAMA" | b"cICP" => length == 4,
            b"cHRM" => length == 32,
            b"sRGB" => length == 1,
            b"sBIT" => length <= 4,
            b"bKGD" => length <= 6,
            b"pHYs" => length == 9,
            _ => false,
        };
        // A chunk is ancillary, and safe to leave out, when its type starts
        // with a lowercase letter.
        ensure!(
            drawn || kind[0].is_ascii_lowercase() && kind.iter().all(u8::is_ascii_alphabetic),
            "That PNG has a part Loom can't read"
        );
        if drawn {
            out.extend_from_slice(&bytes[at..end]);
        }
        if kind == b"IEND" {
            return Ok(out);
        }
        at = end;
    }
}

/// Which way up an EXIF block says the picture is (1 to 8), read from the
/// first image directory of its TIFF data.
fn orientation(tiff: &[u8]) -> Option<u16> {
    let little = match tiff.get(..4)? {
        b"II*\0" => true,
        b"MM\0*" => false,
        _ => return None,
    };
    let u16_at = |at: usize| {
        let b = tiff.get(at..at.checked_add(2)?)?;
        Some(if little {
            u16::from_le_bytes([b[0], b[1]])
        } else {
            u16::from_be_bytes([b[0], b[1]])
        })
    };
    let u32_at = |at: usize| {
        let b = tiff.get(at..at.checked_add(4)?)?;
        Some(if little {
            u32::from_le_bytes([b[0], b[1], b[2], b[3]])
        } else {
            u32::from_be_bytes([b[0], b[1], b[2], b[3]])
        })
    };
    let directory = u32_at(4)? as usize;
    let entries = u16_at(directory)? as usize;
    (0..entries)
        .map(|i| directory + 2 + i * 12)
        // Tag 0x0112, one SHORT.
        .find(|at| u16_at(*at) == Some(0x0112) && u16_at(at + 2) == Some(3))
        .and_then(|at| u16_at(at + 8))
        .filter(|way| (1..=8).contains(way))
}

/// An EXIF block that says only which way up the picture is.
fn orientation_block(way: u16) -> Vec<u8> {
    let mut block = vec![0xff, 0xe1, 0, 34];
    block.extend_from_slice(b"Exif\0\0MM\0*\0\0\0\x08");
    // One entry: tag 0x0112, SHORT, count 1, the value, no next directory.
    block.extend_from_slice(&[0, 1, 0x01, 0x12, 0, 3, 0, 0, 0, 1]);
    block.extend_from_slice(&way.to_be_bytes());
    block.extend_from_slice(&[0, 0, 0, 0, 0, 0]);
    block
}

fn jpeg(bytes: &[u8]) -> Result<Vec<u8>> {
    const CUT: &str = "That JPEG is cut short";
    let mut out = Vec::with_capacity(bytes.len());
    out.extend_from_slice(&bytes[..2]);
    let mut at = 2;
    let mut turned = false;
    let mut headed = false;
    let mut scanned = false;
    loop {
        ensure!(bytes.get(at) == Some(&0xff), "That is not a JPEG picture");
        // Any number of 0xff may pad the gap before a marker.
        while bytes.get(at + 1) == Some(&0xff) {
            at += 1;
        }
        let Some(&marker) = bytes.get(at + 1) else {
            bail!(CUT);
        };
        match marker {
            // The end of the image: whatever follows is not the picture.
            0xd9 => {
                ensure!(scanned, "That JPEG has no picture in it");
                out.extend_from_slice(&[0xff, 0xd9]);
                return Ok(out);
            }
            // Markers that stand alone.
            0x01 | 0xd0..=0xd7 => {
                out.extend_from_slice(&[0xff, marker]);
                at += 2;
                continue;
            }
            _ => {}
        }
        let Some(length) = bytes.get(at + 2..at + 4) else {
            bail!(CUT);
        };
        let length = u16::from_be_bytes([length[0], length[1]]) as usize;
        ensure!(length >= 2, "That is not a JPEG picture");
        let Some(block) = bytes.get(at..at + 2 + length) else {
            bail!(CUT);
        };
        let data = &block[4..];
        let keep = match marker {
            0xe1 => {
                // The first EXIF block's orientation is the only thing read,
                // and it is written out as a block of its own making.
                if !turned
                    && let Some(way) = data.strip_prefix(b"Exif\0\0").and_then(orientation)
                    && way != 1
                {
                    out.extend_from_slice(&orientation_block(way));
                    turned = true;
                }
                false
            }
            0xe0 => {
                // Version, units and density: the header's fixed fields,
                // ending in a thumbnail of no size.
                if !headed
                    && data.starts_with(b"JFIF\0")
                    && let Some(fixed) = data.get(..12)
                {
                    out.extend_from_slice(&[0xff, 0xe0, 0, 16]);
                    out.extend_from_slice(fixed);
                    out.extend_from_slice(&[0, 0]);
                    headed = true;
                }
                false
            }
            // Version, two flag words and the transform: 12 bytes, always.
            0xee => data.starts_with(b"Adobe") && data.len() == 12,
            // Frames, Huffman and arithmetic tables, scans, quantisation
            // tables, line counts, restart intervals and the hierarchical
            // pair. Reserved and extension segments draw nothing.
            0xc0..=0xc7 | 0xc9..=0xcf | 0xda..=0xdf => true,
            _ => false,
        };
        if keep {
            out.extend_from_slice(block);
        }
        at += 2 + length;
        if marker != 0xda {
            continue;
        }
        // A scan's data runs to the next marker: 0xff followed by anything
        // but a stuffed zero, a restart or more padding.
        scanned = true;
        loop {
            let Some(next) = bytes[at..].iter().position(|b| *b == 0xff) else {
                bail!(CUT);
            };
            let found = at + next;
            match bytes.get(found + 1) {
                Some(0x00 | 0xd0..=0xd7) => {
                    out.extend_from_slice(&bytes[at..found + 2]);
                    at = found + 2;
                }
                Some(0xff) => {
                    out.extend_from_slice(&bytes[at..=found]);
                    at = found + 1;
                }
                Some(_) => {
                    out.extend_from_slice(&bytes[at..found]);
                    at = found;
                    break;
                }
                None => bail!(CUT),
            }
        }
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    fn block(marker: u8, data: &[u8]) -> Vec<u8> {
        let mut block = vec![0xff, marker];
        block.extend_from_slice(&(data.len() as u16 + 2).to_be_bytes());
        block.extend_from_slice(data);
        block
    }

    fn chunk(kind: &[u8; 4], data: &[u8]) -> Vec<u8> {
        let mut chunk = (data.len() as u32).to_be_bytes().to_vec();
        chunk.extend_from_slice(kind);
        chunk.extend_from_slice(data);
        // The checksum is carried, not read.
        chunk.extend_from_slice(&[1, 2, 3, 4]);
        chunk
    }

    /// EXIF as a phone writes it, little-endian: a camera model, which way
    /// up (`way`), and a made-up place.
    fn exif(way: u16) -> Vec<u8> {
        let mut data = b"Exif\0\0II*\0\x08\0\0\0".to_vec();
        data.extend_from_slice(&3u16.to_le_bytes());
        // Model (ASCII, 4 bytes inline).
        data.extend_from_slice(&[0x10, 0x01, 2, 0, 4, 0, 0, 0, b'C', b'a', b'm', 0]);
        // Orientation.
        data.extend_from_slice(&[0x12, 0x01, 3, 0, 1, 0, 0, 0]);
        data.extend_from_slice(&way.to_le_bytes());
        data.extend_from_slice(&[0, 0]);
        // A pointer to a GPS directory.
        data.extend_from_slice(&[0x25, 0x88, 4, 0, 1, 0, 0, 0, 50, 0, 0, 0]);
        // A second directory: the thumbnail.
        data.extend_from_slice(&[60, 0, 0, 0]);
        data.extend_from_slice(b"GPS 51.5N 0.1W made-up-place");
        data.extend_from_slice(b"MakerNote made-up-maker thumb made-up-thumb");
        data
    }

    /// A JPEG-shaped file: every kind of block, a scan whose data holds a
    /// stuffed 0xff and a restart, and a trailer after the end.
    pub(crate) fn jpeg_with_metadata(way: u16) -> Vec<u8> {
        let mut file = vec![0xff, 0xd8];
        // JFIF with a 2 by 1 thumbnail, which can be an older picture.
        file.extend(block(0xe0, b"JFIF\0\x01\x02\0\0\x01\0\x01\x02\x01thumb!"));
        file.extend(block(0xe0, b"JFXX\0\x13made-up-thumbnail"));
        file.extend(block(0xe0, b"CIFF made-up-camera"));
        file.extend(block(0xe1, &exif(way)));
        file.extend(block(
            0xe1,
            b"http://ns.adobe.com/xap/1.0/\0<x:xmpmeta>made-up-owner</x:xmpmeta>",
        ));
        file.extend(block(0xe2, b"ICC_PROFILE\0\x01\x01colour"));
        file.extend(block(0xe2, b"MPF\0second-picture"));
        file.extend(block(0xed, b"Photoshop 3.0\08BIM made-up-caption"));
        file.extend(block(0xee, b"Adobe\0d\0\0\0\0\x01"));
        file.extend(block(0xee, b"Adobe made-up-not-a-transform"));
        file.extend(block(0xe2, b"ICC_PROFILEmade-up-not-a-profile"));
        file.extend(block(0xfe, b"made-up-comment"));
        file.extend(block(0xdb, &[0; 65]));
        file.extend(block(0xc0, &[8, 0, 1, 0, 1, 1, 1, 0x11, 0]));
        file.extend(block(0xda, &[1, 1, 0, 0, 0x3f, 0]));
        file.extend_from_slice(&[0x12, 0xff, 0x00, 0x34, 0xff, 0xd0, 0x56]);
        file.extend(block(0xda, &[1, 1, 0, 0, 0x3f, 0]));
        file.extend_from_slice(&[0x78, 0x9a]);
        file.extend_from_slice(&[0xff, 0xd9]);
        file.extend_from_slice(b"trailer made-up-video");
        file
    }

    pub(crate) fn png_with_metadata() -> Vec<u8> {
        let mut file = PNG.to_vec();
        file.extend(chunk(b"IHDR", &[0, 0, 0, 1, 0, 0, 0, 1, 8, 2, 0, 0, 0]));
        file.extend(chunk(b"eXIf", b"MM\0*made-up-place"));
        file.extend(chunk(b"tEXt", b"Author\0made-up-owner"));
        file.extend(chunk(b"iTXt", b"XML:com.adobe.xmp\0\0\0\0\0made-up-xmp"));
        file.extend(chunk(b"zTXt", b"Comment\0\0made-up-zip"));
        file.extend(chunk(b"tIME", &[7, 0xea, 12, 23, 10, 0, 0]));
        file.extend(chunk(b"iCCP", b"made-up-display\0\0profile"));
        file.extend(chunk(b"prVt", b"made-up-private"));
        file.extend(chunk(b"acTL", &[0, 0, 0, 2, 0, 0, 0, 0]));
        file.extend(chunk(b"gAMA", &[0, 0, 0xb1, 0x8f]));
        file.extend(chunk(b"sRGB", &[0]));
        file.extend(chunk(b"pHYs", &[0, 0, 0x0b, 0x13, 0, 0, 0x0b, 0x13, 1]));
        file.extend(chunk(b"PLTE", &[1, 2, 3]));
        file.extend(chunk(b"tRNS", &[0]));
        file.extend(chunk(b"IDAT", b"pixels"));
        file.extend(chunk(b"fdAT", b"\0\0\0\x01made-up-frame"));
        file.extend(chunk(b"IEND", b""));
        file.extend_from_slice(b"trailer made-up-video");
        file
    }

    fn holds(bytes: &[u8], text: &str) -> bool {
        bytes.windows(text.len()).any(|w| w == text.as_bytes())
    }

    #[test]
    fn a_jpeg_keeps_its_picture_and_loses_what_was_written_beside_it() {
        let (kind, clean) = without_metadata(&jpeg_with_metadata(1)).unwrap();
        assert_eq!(kind, mime::IMAGE_JPEG);
        for gone in [
            "Exif",
            "GPS",
            "made-up",
            "Cam",
            "xmpmeta",
            "Photoshop",
            "MPF",
            "thumb",
            "JFXX",
            "CIFF",
            "MakerNote",
            "trailer",
        ] {
            assert!(!holds(&clean, gone), "{gone}");
        }
        // The picture: its tables, both scans with their data, the colour
        // transform, and the end.
        let mut picture = vec![0xff, 0xd8];
        picture.extend(block(0xe0, b"JFIF\0\x01\x02\0\0\x01\0\x01\0\0"));
        picture.extend(block(0xee, b"Adobe\0d\0\0\0\0\x01"));
        picture.extend(block(0xdb, &[0; 65]));
        picture.extend(block(0xc0, &[8, 0, 1, 0, 1, 1, 1, 0x11, 0]));
        picture.extend(block(0xda, &[1, 1, 0, 0, 0x3f, 0]));
        picture.extend_from_slice(&[0x12, 0xff, 0x00, 0x34, 0xff, 0xd0, 0x56]);
        picture.extend(block(0xda, &[1, 1, 0, 0, 0x3f, 0]));
        picture.extend_from_slice(&[0x78, 0x9a, 0xff, 0xd9]);
        assert_eq!(clean, picture);
        // Cleaning a clean file changes nothing.
        assert_eq!(without_metadata(&clean).unwrap().1, clean);
    }

    #[test]
    fn a_colour_profile_does_not_tell_whose_camera_or_screen_it_was() {
        // The end of a profile: its description, naming the device.
        let mut profile = b"ICC_PROFILE\0\x01\x01".to_vec();
        profile.extend_from_slice(b"acspdesc\0\0\0\0Example Monitor SN-MADEUP-0042");
        let picture = |profile: &[u8]| {
            let mut file = vec![0xff, 0xd8];
            file.extend(block(0xe0, b"JFIF\0\x01\x02\0\0\x01\0\x01\0\0"));
            file.extend_from_slice(profile);
            file.extend(block(0xdb, &[0; 65]));
            file.extend(block(0xc0, &[8, 0, 1, 0, 1, 1, 1, 0x11, 0]));
            file.extend(block(0xda, &[1, 1, 0, 0, 0x3f, 0]));
            file.extend_from_slice(&[0x12, 0x34, 0xff, 0xd9]);
            file
        };
        let (kind, clean) = without_metadata(&picture(&block(0xe2, &profile))).unwrap();
        assert_eq!(kind, mime::IMAGE_JPEG);
        assert!(!holds(&clean, "SN-MADEUP-0042"));
        assert!(!holds(&clean, "ICC_PROFILE"));
        // Every other part of the picture is there, in order, and it walks.
        assert_eq!(clean, picture(b""));
        assert_eq!(without_metadata(&clean).unwrap().1, clean);
    }

    #[test]
    fn a_turned_jpeg_stays_turned_and_says_nothing_else() {
        let (_, clean) = without_metadata(&jpeg_with_metadata(6)).unwrap();
        for gone in ["GPS", "Cam", "MakerNote", "thumb", "made-up"] {
            assert!(!holds(&clean, gone), "{gone}");
        }
        let kept = clean
            .windows(6)
            .position(|w| w == b"Exif\0\0")
            .map(|at| &clean[at + 6..at + 32])
            .unwrap();
        assert_eq!(orientation(kept), Some(6));
        // The whole block is the orientation and nothing more.
        assert_eq!(
            clean.len(),
            without_metadata(&jpeg_with_metadata(1)).unwrap().1.len() + 36
        );
        assert_eq!(without_metadata(&clean).unwrap().1, clean);
    }

    #[test]
    fn a_png_keeps_its_picture_and_loses_what_was_written_beside_it() {
        let (kind, clean) = without_metadata(&png_with_metadata()).unwrap();
        assert_eq!(kind, mime::IMAGE_PNG);
        for gone in [
            "eXIf", "tEXt", "iTXt", "zTXt", "tIME", "iCCP", "prVt", "acTL", "fdAT", "made-up",
            "trailer",
        ] {
            assert!(!holds(&clean, gone), "{gone}");
        }
        let mut picture = PNG.to_vec();
        picture.extend(chunk(b"IHDR", &[0, 0, 0, 1, 0, 0, 0, 1, 8, 2, 0, 0, 0]));
        picture.extend(chunk(b"gAMA", &[0, 0, 0xb1, 0x8f]));
        picture.extend(chunk(b"sRGB", &[0]));
        picture.extend(chunk(b"pHYs", &[0, 0, 0x0b, 0x13, 0, 0, 0x0b, 0x13, 1]));
        picture.extend(chunk(b"PLTE", &[1, 2, 3]));
        picture.extend(chunk(b"tRNS", &[0]));
        picture.extend(chunk(b"IDAT", b"pixels"));
        picture.extend(chunk(b"IEND", b""));
        assert_eq!(clean, picture);
    }

    #[test]
    fn a_png_with_a_chunk_it_cannot_be_drawn_without_is_refused() {
        // A critical chunk nobody knows: leaving it out would change the
        // picture, and keeping it would send whatever it holds.
        for kind in [b"ABCD", b"CgBI", b"1234"] {
            let mut file = PNG.to_vec();
            file.extend(chunk(b"IHDR", &[0, 0, 0, 1, 0, 0, 0, 1, 8, 2, 0, 0, 0]));
            file.extend(chunk(kind, b"made-up"));
            file.extend(chunk(b"IDAT", b"pixels"));
            file.extend(chunk(b"IEND", b""));
            assert!(without_metadata(&file).is_err(), "{kind:?}");
        }
    }

    #[test]
    fn a_png_chunk_of_the_wrong_size_carries_nothing_through() {
        // A known name doesn't vouch for what is in it.
        let png = |head: &[u8], extra: &[u8], end: &[u8]| {
            let mut file = PNG.to_vec();
            file.extend(chunk(b"IHDR", head));
            file.extend_from_slice(extra);
            file.extend(chunk(b"IDAT", b"pixels"));
            file.extend(chunk(b"IEND", end));
            file
        };
        let head = [0, 0, 0, 1, 0, 0, 0, 1, 8, 2, 0, 0, 0];
        for kind in [
            b"tRNS", b"gAMA", b"cHRM", b"sRGB", b"sBIT", b"cICP", b"bKGD", b"pHYs",
        ] {
            let file = png(&head, &chunk(kind, &b"made-up".repeat(40)), b"");
            let (_, clean) = without_metadata(&file).unwrap();
            assert_eq!(clean, png(&head, b"", b""), "{kind:?}");
        }
        assert!(without_metadata(&png(&head, b"", b"made-up")).is_err());
        assert!(without_metadata(&png(b"made-up", b"", b"")).is_err());
    }

    #[test]
    fn a_jpeg_segment_nobody_draws_with_is_left_out() {
        for marker in [0x02, 0xbf, 0xc8, 0xf0, 0xfd] {
            let mut file = vec![0xff, 0xd8];
            file.extend(block(marker, b"made-up"));
            file.extend(block(0xda, &[1, 1, 0, 0, 0x3f, 0]));
            file.extend_from_slice(&[0x12, 0xff, 0xd9]);
            let (_, clean) = without_metadata(&file).unwrap();
            assert!(!holds(&clean, "made-up"), "{marker:x}");
        }
    }

    #[test]
    fn a_jfif_block_too_short_to_rewrite_is_left_out() {
        let mut file = vec![0xff, 0xd8];
        file.extend(block(0xe0, b"JFIF\0made"));
        file.extend(block(0xda, &[1, 1, 0, 0, 0x3f, 0]));
        file.extend_from_slice(&[0x12, 0xff, 0xd9]);
        let (_, clean) = without_metadata(&file).unwrap();
        assert!(!holds(&clean, "JFIF"));
    }

    #[test]
    fn a_file_that_cannot_be_walked_is_refused() {
        let jpeg = jpeg_with_metadata(1);
        let png = png_with_metadata();
        // Cut anywhere before the end of the picture.
        let picture_end = jpeg.len() - b"trailer made-up-video".len();
        for cut in [3, 10, 40, picture_end - 3, picture_end - 1] {
            assert!(without_metadata(&jpeg[..cut]).is_err(), "jpeg {cut}");
        }
        let picture_end = png.len() - b"trailer made-up-video".len();
        for cut in [8, 12, 30, picture_end - 1] {
            assert!(without_metadata(&png[..cut]).is_err(), "png {cut}");
        }
        // A length that runs past the file, or wraps.
        let mut long = PNG.to_vec();
        long.extend_from_slice(&[0xff, 0xff, 0xff, 0xff]);
        long.extend_from_slice(b"IHDRdata");
        assert!(without_metadata(&long).is_err());
        assert!(without_metadata(b"\x89PNG\r\n\x1a\nmade-up").is_err());
        assert!(without_metadata(&[0xff, 0xd8, 0xff, 0xd9]).is_err());
        assert!(without_metadata(b"GIF89a").is_err());
        assert!(without_metadata(&vec![0xff; 5 * 1024 * 1024 + 1]).is_err());
    }
}
