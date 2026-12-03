import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis_auth/googleapis_auth.dart' as auth;

import '../config/drive_config.dart';

const String kDriveFileScope = 'https://www.googleapis.com/auth/drive.file';

class GoogleDriveSession {
  final GoogleSignInAccount user;
  final auth.AuthClient client;
  final drive.DriveApi api;

  GoogleDriveSession(this.user, this.client) : api = drive.DriveApi(client);

  void close() => client.close();
}

class GoogleDriveAuth {
  final GoogleSignIn _googleSignIn;
  GoogleSignInAccount? _user;

  GoogleDriveAuth({GoogleSignIn? googleSignIn})
      : _googleSignIn = googleSignIn ?? GoogleSignIn.instance;

  Future<GoogleDriveSession> authenticate({bool interactive = true}) async {
    await _googleSignIn.initialize(serverClientId: kGoogleServerClientId);
    var user = _user;
    if (user == null) {
      final lightweight = _googleSignIn.attemptLightweightAuthentication();
      if (lightweight != null) user = await lightweight;
    }
    if (user == null) {
      if (!interactive) {
        throw const GoogleSignInException(
          code: GoogleSignInExceptionCode.unknownError,
          description: 'No active Google sign-in session.',
        );
      }
      user = await _googleSignIn.authenticate();
    }
    _user = user;
    final existing = await user.authorizationClient
        .authorizationForScopes(<String>[kDriveFileScope]);
    final authorization = existing ??
        await user.authorizationClient.authorizeScopes(<String>[kDriveFileScope]);
    return GoogleDriveSession(
      user,
      authorization.authClient(scopes: <String>[kDriveFileScope]),
    );
  }
}
