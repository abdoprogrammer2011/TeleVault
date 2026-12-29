import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/browser_client.dart';
import 'package:http/http.dart' as http;

class ApiClient extends http.BaseClient {
  final String baseUrl;
  final FlutterSecureStorage _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  final http.Client _transport;
  String? accessToken;
  String? refreshToken;
  String? userEmail;
  String? userId;
  bool? telegramLinked;
  Map<String, dynamic>? keyRecord;
  Future<bool>? _refreshInProgress;

  ApiClient({required this.baseUrl}) : _transport = _createTransport();

  static http.Client _createTransport() {
    if (kIsWeb) return BrowserClient()..withCredentials = true;
    return http.Client();
  }

  bool get hasSession => accessToken != null;

  Map<String, String> get _headers => {
        'content-type': 'application/json',
        if (accessToken != null) 'authorization': 'Bearer $accessToken',
      };

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = await request.finalize().toBytes();
    final headers = Map<String, String>.from(request.headers);
    final abortTrigger = request is http.AbortableRequest ? request.abortTrigger : null;
    if (accessToken != null) headers.putIfAbsent('authorization', () => 'Bearer $accessToken');
    final response = await _dispatch(
      request.method,
      request.url,
      headers,
      body,
      abortTrigger: abortTrigger,
    );
    if (response.statusCode != 401 || !_canRefresh(request.url)) return response;
    if (!await _refreshSession()) {
      await clearSession();
      return response;
    }
    await response.stream.drain<void>();
    headers['authorization'] = 'Bearer $accessToken';
    return _dispatch(
      request.method,
      request.url,
      headers,
      body,
      abortTrigger: abortTrigger,
    );
  }

  Future<http.StreamedResponse> _dispatch(
    String method,
    Uri url,
    Map<String, String> headers,
    Uint8List body,
    {Future<void>? abortTrigger}
  ) {
    final request = abortTrigger == null
        ? http.Request(method, url)
        : http.AbortableRequest(method, url, abortTrigger: abortTrigger);
    request
      ..headers.addAll(headers)
      ..bodyBytes = body;
    return _transport.send(request);
  }

  bool _canRefresh(Uri url) {
    if (accessToken == null) return false;
    final path = url.path;
    return !path.endsWith('/auth/login') &&
        !path.endsWith('/auth/register') &&
        !path.endsWith('/auth/refresh') &&
        !path.endsWith('/auth/logout');
  }

  Future<bool> restoreSession() async {
    accessToken = await _storage.read(key: 'access_token');
    refreshToken = await _storage.read(key: 'refresh_token');
    userEmail = await _storage.read(key: 'user_email');
    userId = await _storage.read(key: 'user_id');
    final linked = await _storage.read(key: 'telegram_linked');
    telegramLinked = linked == null ? null : linked == 'true';
    if (refreshToken == null) return false;
    final restored = await _refreshSession();
    if (!restored) await clearSession();
    return restored;
  }

  Future<bool> _refreshSession() {
    final ongoing = _refreshInProgress;
    if (ongoing != null) return ongoing;
    final refresh = _performRefresh();
    _refreshInProgress = refresh;
    return refresh.whenComplete(() {
      if (identical(_refreshInProgress, refresh)) _refreshInProgress = null;
    });
  }

  Future<bool> _performRefresh() async {
    final request = http.Request('POST', Uri.parse('$baseUrl/api/v1/auth/refresh'))
      ..headers['content-type'] = 'application/json';
    if (refreshToken == null) return false;
    request.headers['x-televault-session'] = 'secure-storage';
    request.body = jsonEncode({'refresh_token': refreshToken});
    final response = await http.Response.fromStream(await _transport.send(request));
    if (response.statusCode == 401) return false;
    final body = _decodeBody(response);
    if (response.statusCode >= 400) throw ApiException(response.statusCode, body);
    accessToken = body['access_token'] as String?;
    refreshToken = body['refresh_token'] as String?;
    userId = (body['user'] as Map<String, dynamic>?)?['id'] as String?;
    userEmail = (body['user'] as Map<String, dynamic>?)?['email'] as String? ?? userEmail;
    telegramLinked = body['telegram_linked'] as bool? ?? telegramLinked;
    keyRecord = body['key_record'] as Map<String, dynamic>?;
    if (accessToken == null || refreshToken == null) {
      throw const FormatException('Refresh response omitted session tokens');
    }
    await _persistSession();
    return true;
  }

  Future<void> _persistSession() async {
    await _writeOrDelete('access_token', accessToken);
    await _writeOrDelete('user_email', userEmail);
    await _writeOrDelete('user_id', userId);
    await _writeOrDelete('telegram_linked', telegramLinked?.toString());
    await _writeOrDelete('refresh_token', refreshToken);
  }

  Future<void> _writeOrDelete(String key, String? value) async {
    if (value == null) {
      await _storage.delete(key: key);
    } else {
      await _storage.write(key: key, value: value);
    }
  }

  Future<void> clearSession() async {
    accessToken = null;
    refreshToken = null;
    userEmail = null;
    userId = null;
    telegramLinked = null;
    keyRecord = null;
    await Future.wait([
      _storage.delete(key: 'access_token'),
      _storage.delete(key: 'refresh_token'),
      _storage.delete(key: 'user_email'),
      _storage.delete(key: 'user_id'),
      _storage.delete(key: 'telegram_linked'),
    ]);
  }

  @override
  void close() {
    _transport.close();
  }

  Future<Map<String, dynamic>> login({
    required String email,
    required String password,
    String? totp,
  }) async {
    final response = await post(
      Uri.parse('$baseUrl/api/v1/auth/login'),
      headers: {
        'content-type': 'application/json',
        'x-televault-session': 'secure-storage',
      },
      body: jsonEncode({'login_email': email, 'login_password': password, if (totp != null) 'totp': totp}),
    );
    final body = _decode(response);
    accessToken = body['access_token'] as String?;
    refreshToken = body['refresh_token'] as String?;
    final user = body['user'] as Map<String, dynamic>?;
    userEmail = user?['email'] as String? ?? email.trim().toLowerCase();
    userId = user?['id'] as String?;
    telegramLinked = body['telegram_linked'] as bool? ?? false;
    keyRecord = body['key_record'] as Map<String, dynamic>?;
    if (accessToken == null || refreshToken == null) {
      throw const FormatException('Login response omitted session tokens');
    }
    await _persistSession();
    return body;
  }

  Future<Map<String, dynamic>> register(Map<String, dynamic> payload) async {
    final response = await post(
      Uri.parse('$baseUrl/api/v1/auth/register'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode(payload),
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> totpSetup() async {
    final response = await post(
      Uri.parse('$baseUrl/api/v1/auth/totp/setup'),
      headers: _headers,
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> totpEnable(String code) async {
    final response = await post(
      Uri.parse('$baseUrl/api/v1/auth/totp/enable'),
      headers: _headers,
      body: jsonEncode({'totp': code}),
    );
    return _decode(response);
  }

  Future<void> revokeSessions() async {
    final response = await post(
      Uri.parse('$baseUrl/api/v1/auth/sessions/revoke'),
      headers: _headers,
    );
    _decode(response);
  }

  Future<Map<String, dynamic>> refresh() async {
    if (!await _refreshSession()) throw ApiException(401, {'error': 'Session expired'});
    return {
      'access_token': accessToken,
      'user': {'id': userId, 'email': userEmail},
      'key_record': keyRecord,
      'telegram_linked': telegramLinked,
    };
  }

  Future<void> logout() async {
    try {
      final response = await post(
        Uri.parse('$baseUrl/api/v1/auth/logout'),
        headers: {
          ..._headers,
          'x-televault-session': 'secure-storage',
        },
        body: jsonEncode({'refresh_token': refreshToken}),
      );
      _decode(response);
    } finally {
      await clearSession();
    }
  }

  Future<Map<String, dynamic>> telegramLinkStart() async {
    final response = await post(
      Uri.parse('$baseUrl/api/v1/telegram/link/start'),
      headers: _headers,
      body: jsonEncode(<String, dynamic>{}),
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> telegramLinkStatus() async {
    final response = await get(
      Uri.parse('$baseUrl/api/v1/telegram/link/status'),
      headers: _headers,
    );
    final body = _decode(response);
    telegramLinked = body['state'] == 'linked';
    await _writeOrDelete('telegram_linked', telegramLinked.toString());
    return body;
  }

  Future<Map<String, dynamic>> createFile(Map<String, dynamic> payload) async {
    final response = await post(
      Uri.parse('$baseUrl/api/v1/files'),
      headers: _headers,
      body: jsonEncode(payload),
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> createVersion(String fileId, Map<String, dynamic> payload) async {
    final response = await post(
      Uri.parse('$baseUrl/api/v1/files/$fileId/versions'),
      headers: _headers,
      body: jsonEncode(payload),
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> putChunk({
    required String fileId,
    required String versionId,
    required int index,
    required Uint8List bytes,
    required String idempotencyKey,
    required String chunkId,
    required String ciphertextHash,
    required bool isLast,
    Future<void>? abortTrigger,
    bool Function()? isCancelled,
    void Function(int retryCount, Duration delay)? onRetry,
  }) async {
    var retries = 0;
    while (true) {
      try {
        final request = abortTrigger == null
            ? http.Request(
                'PUT',
                Uri.parse('$baseUrl/api/v1/files/$fileId/versions/$versionId/chunks/$index'),
              )
            : http.AbortableRequest(
                'PUT',
                Uri.parse('$baseUrl/api/v1/files/$fileId/versions/$versionId/chunks/$index'),
                abortTrigger: abortTrigger,
              );
        request
          ..headers.addAll({
            'authorization': 'Bearer $accessToken',
            'content-type': 'application/octet-stream',
            'idempotency-key': idempotencyKey,
            'x-televault-chunk-id': chunkId,
            'x-televault-ciphertext-sha256': ciphertextHash,
            'x-televault-is-last': isLast.toString(),
          })
          ..bodyBytes = bytes;
        final streamedResponse = await send(request);
        final response = await http.Response.fromStream(streamedResponse);
        final result = _decode(response);
        if (result['confirmed'] != true) {
          throw ApiException(
            503,
            {'error': {'message': 'The server has not confirmed this chunk yet'}},
          );
        }
        return result;
      } catch (error) {
        if (isCancelled?.call() == true) rethrow;
        final delay = _chunkRetryDelay(error, retries);
        if (delay == null || retries >= 3) rethrow;
        retries++;
        onRetry?.call(retries, delay);
        await _waitForRetry(delay, abortTrigger);
        if (isCancelled?.call() == true) {
          throw StateError('Upload cancelled');
        }
      }
    }
  }

  Duration? _chunkRetryDelay(Object error, int retries) {
    if (error is ApiException) {
      if (error.status != 408 && error.status != 429 && error.status < 500) {
        return null;
      }
      return error.retryAfter ?? Duration(seconds: 1 << retries);
    }
    if (error is http.ClientException || error is TimeoutException) {
      return Duration(seconds: 1 << retries);
    }
    return null;
  }

  Future<void> _waitForRetry(Duration delay, Future<void>? abortTrigger) async {
    final timer = Future<void>.delayed(delay);
    if (abortTrigger == null) {
      await timer;
    } else {
      await Future.any<void>([timer, abortTrigger]);
    }
  }

  Future<Map<String, dynamic>> resume(String fileId, String versionId) async {
    final response = await get(
      Uri.parse('$baseUrl/api/v1/files/$fileId/versions/$versionId/resume'),
      headers: _headers,
    );
    return _decode(response);
  }

  Future<http.Response> getChunk(String fileId, String versionId, int index) async {
    return get(
      Uri.parse('$baseUrl/api/v1/files/$fileId/versions/$versionId/chunks/$index'),
      headers: {'authorization': 'Bearer $accessToken'},
    );
  }

  Future<Map<String, dynamic>> folders() async {
    final response = await get(Uri.parse('$baseUrl/api/v1/folders'), headers: _headers);
    return _decode(response);
  }

  Future<Map<String, dynamic>> files({bool includeTrash = false}) async {
    final response = await get(
      Uri.parse('$baseUrl/api/v1/files${includeTrash ? '?trash=true' : ''}'),
      headers: _headers,
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> createFolder(String encryptedMetadata, {String? parentFolderId}) async {
    final response = await post(
      Uri.parse('$baseUrl/api/v1/folders'),
      headers: _headers,
      body: jsonEncode({'encrypted_metadata': encryptedMetadata, if (parentFolderId != null) 'parent_folder_id': parentFolderId}),
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> updateFolder(String folderId, String? encryptedMetadata, {String? parentFolderId}) async {
    final response = await patch(
      Uri.parse('$baseUrl/api/v1/folders/$folderId'),
      headers: _headers,
      body: jsonEncode({if (encryptedMetadata != null) 'encrypted_metadata': encryptedMetadata, if (parentFolderId != null) 'parent_folder_id': parentFolderId}),
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> deleteFolder(String folderId) async {
    final response = await delete(Uri.parse('$baseUrl/api/v1/folders/$folderId'), headers: _headers);
    return _decode(response);
  }

  Future<Map<String, dynamic>> moveFileToFolder(String fileId, String? folderId) async {
    final response = await patch(
      Uri.parse('$baseUrl/api/v1/files/$fileId/folder'),
      headers: _headers,
      body: jsonEncode({if (folderId != null) 'folder_id': folderId}),
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> versions(String fileId) async {
    final response = await get(Uri.parse('$baseUrl/api/v1/files/$fileId/versions'), headers: _headers);
    return _decode(response);
  }

  Future<Map<String, dynamic>> selectVersion(String fileId, String versionId) async {
    final response = await post(Uri.parse('$baseUrl/api/v1/files/$fileId/versions/$versionId/select'), headers: _headers);
    return _decode(response);
  }

  Future<Map<String, dynamic>> trashFile(String fileId) async {
    final response = await post(Uri.parse('$baseUrl/api/v1/files/$fileId/trash'), headers: _headers);
    return _decode(response);
  }

  Future<Map<String, dynamic>> restoreFile(String fileId) async {
    final response = await post(Uri.parse('$baseUrl/api/v1/files/$fileId/restore'), headers: _headers);
    return _decode(response);
  }

  Future<Map<String, dynamic>> purgeDueTrash() async {
    final response = await post(Uri.parse('$baseUrl/api/v1/trash/purge-due'), headers: _headers);
    return _decode(response);
  }

  Future<Map<String, dynamic>> statusDashboard() async {
    final response = await get(Uri.parse('$baseUrl/api/v1/status'), headers: _headers);
    return _decode(response);
  }

  Future<Map<String, dynamic>> createShare({
    required String fileId,
    required String versionId,
    required String expiresAt,
  }) async {
    final response = await post(
      Uri.parse('$baseUrl/api/v1/shares'),
      headers: _headers,
      body: jsonEncode({'file_id': fileId, 'version_id': versionId, 'expires_at': expiresAt}),
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> revokeShare(String shareId) async {
    final response = await post(Uri.parse('$baseUrl/api/v1/shares/$shareId/revoke'), headers: _headers);
    return _decode(response);
  }

  Future<Map<String, dynamic>> publicShare(String publicId) async {
    final response = await get(Uri.parse('$baseUrl/api/v1/shares/public/$publicId'));
    return _decode(response);
  }

  Future<Map<String, dynamic>> storeDedup(String hmacSha256, String fileVersionId) async {
    final response = await put(
      Uri.parse('$baseUrl/api/v1/dedup'),
      headers: _headers,
      body: jsonEncode({'hmac_sha256': hmacSha256, 'file_version_id': fileVersionId}),
    );
    return _decode(response);
  }

  Map<String, dynamic> _decode(http.Response response) {
    final body = _decodeBody(response);
    if (response.statusCode >= 400) {
      throw ApiException(response.statusCode, body, response.headers);
    }
    return body;
  }

  Map<String, dynamic> _decodeBody(http.Response response) =>
      response.body.isEmpty ? <String, dynamic>{} : jsonDecode(response.body) as Map<String, dynamic>;
}

class ApiException implements Exception {
  final int status;
  final Map<String, dynamic> body;
  final Map<String, String> headers;
  ApiException(this.status, this.body, [this.headers = const {}]);

  Duration? get retryAfter {
    final seconds = int.tryParse(headers['retry-after'] ?? '');
    if (seconds != null && seconds >= 0) return Duration(seconds: seconds);
    final nestedError = body['error'];
    if (nestedError is Map<String, dynamic>) {
      final retrySeconds = int.tryParse('${nestedError['retry_after'] ?? ''}');
      if (retrySeconds != null && retrySeconds >= 0) {
        return Duration(seconds: retrySeconds);
      }
    }
    return null;
  }

  @override
  String toString() => 'API $status: ${body['error'] ?? body}';
}
