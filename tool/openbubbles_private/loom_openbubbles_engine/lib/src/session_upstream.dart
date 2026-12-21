import 'upstream/api/api.dart' as u;
import 'upstream/lib.dart' as u;

/// Exact calls from OpenBubbles eed1b633 setup_view.dart / rust api.rs.
/// Injectable for offline state-machine tests. No logger or unrelated Apple
/// service clients are initialized here. Original native auth/registration
/// still retain their original internal delegate and service behavior.
class OpenBubblesSessionUpstream {
  u.SavedHardwareState? readHardware(String path) => u.readHardware(path: path);
  u.IdsngmIdentity decodeIdentity(List<int> bytes) =>
      u.decodeIdentity(identity: bytes);
  u.IdsngmIdentity newIdentity() => u.newNgmIdentity();
  Future<u.JoinedOsConfig> configFromEncoded(List<int> bytes) =>
      u.configFromEncoded(encoded: bytes);
  Future<u.DeviceInfo> deviceInfo(u.JoinedOsConfig config) =>
      u.getDeviceInfo(config: config);
  Future<void> setIdentity(
          String path, u.JoinedOsConfig config, u.IdsngmIdentity identity) =>
      u.setIdentity(statePath: path, config: config, identity: identity);
  bool hasSavedSignIn(String path) => u.getAvailableUser(path: path) != null;
  List<u.IdsUser>? restoreUsers(String path) => u.restoreUsers(path: path);
  Future<(u.ApsConnection, u.PushError?)> setupPush(
          String path,
          u.JoinedOsConfig config,
          u.IdsngmIdentity identity,
          u.ApsState? state) =>
      u.setupPush(
          statePath: path, config: config, identity: identity, state: state);
  u.ReceiverApsMessage subscribe(u.ApsConnection conn) =>
      u.subscribeConn(conn: conn);
  Future<u.ArcIdmsAuthListener> makeIdms(u.ApsConnection conn) =>
      u.makeIdms(conn: conn);
  Future<u.ArcAnisetteClientDefaultAnisetteProvider> makeAnisette(
          String path, u.JoinedOsConfig config, u.ApsConnection conn) =>
      u.makeAnisette(path: path, config: config, conn: conn);
  Future<u.ArcMutexAppleAccountDefaultAnisetteProvider?> restoreAccount(
          String path,
          u.JoinedOsConfig config,
          u.ApsConnection conn,
          u.ArcAnisetteClientDefaultAnisetteProvider anisette) =>
      u.restoreAccount(
          path: path, config: config, conn: conn, anisette: anisette);
  Future<(u.ArcMutexAppleAccountDefaultAnisetteProvider, u.LoginState)> tryAuth(
          String path,
          u.JoinedOsConfig config,
          u.ApsConnection conn,
          u.ArcAnisetteClientDefaultAnisetteProvider anisette,
          (String, String)? creds) =>
      u.tryAuth(
          path: path,
          conf: config,
          conn: conn,
          anisette: anisette,
          creds: creds);
  Future<u.IdsUser?> tryIcloudLogin(String path, u.JoinedOsConfig config,
          u.ArcMutexAppleAccountDefaultAnisetteProvider account) =>
      u.tryIcloudLogin(path: path, conf: config, account: account);
  Future<(u.CircleClientSessionDefaultAnisetteProvider, u.LoginState, String?)>
      sendDeviceCode(u.ArcMutexAppleAccountDefaultAnisetteProvider account,
              u.ApsConnection conn) =>
          u.send2FaToDevices(state: account, conn: conn);
  Future<(List<u.TrustedPhoneNumber>, u.LoginState?)> smsOptions(
          u.ArcMutexAppleAccountDefaultAnisetteProvider account) =>
      u.get2FaSmsOpts(state: account);
  Future<u.LoginState> sendSms(
          u.ArcMutexAppleAccountDefaultAnisetteProvider account,
          u.CircleClientSessionDefaultAnisetteProvider? circle,
          int phoneId) =>
      u.send2FaSms(account: account, locked: circle, phoneId: phoneId);
  Future<(u.LoginState, u.IdsUser?)> verifyDevice(
          String path,
          u.CircleClientSessionDefaultAnisetteProvider circle,
          u.ArcAnisetteClientDefaultAnisetteProvider anisette,
          u.JoinedOsConfig config,
          u.ArcMutexAppleAccountDefaultAnisetteProvider account,
          u.ReceiverApsMessage receiver,
          u.ArcIdmsAuthListener idms,
          String code) =>
      u.verify2Fa(
          path: path,
          client: circle,
          anisette: anisette,
          osConfig: config,
          account: account,
          watcher: receiver,
          idms: idms,
          code: code);
  Future<(u.LoginState, u.IdsUser?)> verifySms(
          String path,
          u.ArcMutexAppleAccountDefaultAnisetteProvider account,
          u.ArcAnisetteClientDefaultAnisetteProvider anisette,
          u.JoinedOsConfig config,
          u.VerifyBody body,
          String code) =>
      u.verify2FaSms(
          path: path,
          accountMut: account,
          anisette: anisette,
          config: config,
          body: body,
          code: code);
  Future<(String, u.UpdateAccountFinish)> terms(
          u.ArcMutexAppleAccountDefaultAnisetteProvider account,
          u.JoinedOsConfig config) =>
      u.updateAccountHeaders(account: account, config: config);
  Future<u.IdsUser> acceptTerms(
          String path,
          u.ArcMutexAppleAccountDefaultAnisetteProvider account,
          u.JoinedOsConfig config,
          u.UpdateAccountFinish finish) =>
      u.doLogin(path: path, account: account, osConfig: config, finish: finish);
  u.IdsUser duplicateUser(u.IdsUser user) => u.duplicateUser(user: user);
  Future<(List<u.IdsUser>?, u.SupportAlert?)> register(
          String path,
          u.JoinedOsConfig config,
          u.ApsConnection conn,
          u.IdsngmIdentity identity,
          List<u.IdsUser> users) =>
      u.registerIds(
          path: path,
          config: config,
          aps: conn,
          identity: identity,
          users: users);
  Future<u.ArcImClient> makeClient(String path, u.ApsConnection conn,
          u.IdsngmIdentity identity, List<u.IdsUser> users) =>
      u.makeImclient(path: path, conn: conn, identity: identity, users: users);
  Future<u.RegisterState> registrationState(u.ArcImClient client) =>
      u.getRegstate(state: client);
  Future<List<String>> handles(u.ArcImClient client) =>
      u.getHandles(state: client);
  void closeClient(u.ArcImClient client) => u.closeClient(client: client);
  void closeAps(u.ApsConnection conn) => u.closeAps(aps: conn);
}
