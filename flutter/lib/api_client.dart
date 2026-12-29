import 'dart:convert';
import 'package:http/http.dart' as http;

class ApiClient {
  final String baseUrl;
  String? accessToken;

  ApiClient({required this.baseUrl});

  Map<String, String> get _headers => {
        'content-type': 'application/json',
        if (accessToken != null) 'authorization': 'Bearer $accessToken',
      };

  Future<Map<String, dynamic>> login({
    required String email,
    required String password,
    String? totp,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/api/v1/auth/login'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({'login_email': email, 'login_password': password, if (totp != null) 'totp': totp}),
    );
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode >= 400) throw ApiException(response.statusCode, body);
    accessToken = body['access_token'] as String?;
    return body;
  }

  Future<Map<String, dynamic>> register(Map<String, dynamic> payload) async {
    final response = await http.post(
      Uri.parse('$baseUrl/api/v1/auth/register'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode(payload),
    );
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode >= 400) throw ApiException(response.statusCode, body);
    return body;
  }

  Future<Map<String, dynamic>> totpSetup() async {
    final response = await http.post(
      Uri.parse('$baseUrl/api/v1/auth/totp/setup'),
      headers: _headers,
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> totpEnable(String code) async {
    final response = await http.post(
      Uri.parse('$baseUrl/api/v1/auth/totp/enable'),
      headers: _headers,
      body: jsonEncode({'totp': code}),
    );
    return _decode(response);
  }

  Future<void> revokeSessions() async {
    final response = await http.post(
      Uri.parse('$baseUrl/api/v1/auth/sessions/revoke'),
      headers: _headers,
    );
    _decode(response);
  }

  Future<Map<String, dynamic>> refresh() async {
    final response = await http.post(
      Uri.parse('$baseUrl/api/v1/auth/refresh'),
      headers: const {'content-type': 'application/json'},
    );
    final body = _decode(response);
    accessToken = body['access_token'] as String?;
    return body;
  }

  Future<void> logout() async {
    final response = await http.post(
      Uri.parse('$baseUrl/api/v1/auth/logout'),
      headers: _headers,
    );
    _decode(response);
    accessToken = null;
  }

  Future<Map<String, dynamic>> telegramLinkStart() async {
    final response = await http.post(
      Uri.parse('$baseUrl/api/v1/telegram/link/start'),
      headers: _headers,
      body: jsonEncode(<String, dynamic>{}),
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> telegramLinkStatus() async {
    final response = await http.get(
      Uri.parse('$baseUrl/api/v1/telegram/link/status'),
      headers: _headers,
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> createFile(Map<String, dynamic> payload) async {
    final response = await http.post(
      Uri.parse('$baseUrl/api/v1/files'),
      headers: _headers,
      body: jsonEncode(payload),
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> createVersion(String fileId, Map<String, dynamic> payload) async {
    final response = await http.post(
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
    required List<int> bytes,
    required String idempotencyKey,
    required String chunkId,
    required String ciphertextHash,
    required bool isLast,
  }) async {
    final response = await http.put(
      Uri.parse('$baseUrl/api/v1/files/$fileId/versions/$versionId/chunks/$index'),
      headers: {
        'authorization': 'Bearer $accessToken',
        'content-type': 'application/octet-stream',
        'idempotency-key': idempotencyKey,
        'x-televault-chunk-id': chunkId,
        'x-televault-ciphertext-sha256': ciphertextHash,
        'x-televault-is-last': isLast.toString(),
      },
      body: bytes,
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> resume(String fileId, String versionId) async {
    final response = await http.get(
      Uri.parse('$baseUrl/api/v1/files/$fileId/versions/$versionId/resume'),
      headers: _headers,
    );
    return _decode(response);
  }

  Future<http.Response> getChunk(String fileId, String versionId, int index) async {
    return http.get(
      Uri.parse('$baseUrl/api/v1/files/$fileId/versions/$versionId/chunks/$index'),
      headers: {'authorization': 'Bearer $accessToken'},
    );
  }

  Future<Map<String, dynamic>> folders() async {
    final response = await http.get(Uri.parse('$baseUrl/api/v1/folders'), headers: _headers);
    return _decode(response);
  }

  Future<Map<String, dynamic>> files({bool includeTrash = false}) async {
    final response = await http.get(
      Uri.parse('$baseUrl/api/v1/files${includeTrash ? '?trash=true' : ''}'),
      headers: _headers,
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> createFolder(String encryptedMetadata, {String? parentFolderId}) async {
    final response = await http.post(
      Uri.parse('$baseUrl/api/v1/folders'),
      headers: _headers,
      body: jsonEncode({'encrypted_metadata': encryptedMetadata, if (parentFolderId != null) 'parent_folder_id': parentFolderId}),
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> updateFolder(String folderId, String? encryptedMetadata, {String? parentFolderId}) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/api/v1/folders/$folderId'),
      headers: _headers,
      body: jsonEncode({if (encryptedMetadata != null) 'encrypted_metadata': encryptedMetadata, if (parentFolderId != null) 'parent_folder_id': parentFolderId}),
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> deleteFolder(String folderId) async {
    final response = await http.delete(Uri.parse('$baseUrl/api/v1/folders/$folderId'), headers: _headers);
    return _decode(response);
  }

  Future<Map<String, dynamic>> moveFileToFolder(String fileId, String? folderId) async {
    final response = await http.patch(
      Uri.parse('$baseUrl/api/v1/files/$fileId/folder'),
      headers: _headers,
      body: jsonEncode({if (folderId != null) 'folder_id': folderId}),
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> versions(String fileId) async {
    final response = await http.get(Uri.parse('$baseUrl/api/v1/files/$fileId/versions'), headers: _headers);
    return _decode(response);
  }

  Future<Map<String, dynamic>> selectVersion(String fileId, String versionId) async {
    final response = await http.post(Uri.parse('$baseUrl/api/v1/files/$fileId/versions/$versionId/select'), headers: _headers);
    return _decode(response);
  }

  Future<Map<String, dynamic>> trashFile(String fileId) async {
    final response = await http.post(Uri.parse('$baseUrl/api/v1/files/$fileId/trash'), headers: _headers);
    return _decode(response);
  }

  Future<Map<String, dynamic>> restoreFile(String fileId) async {
    final response = await http.post(Uri.parse('$baseUrl/api/v1/files/$fileId/restore'), headers: _headers);
    return _decode(response);
  }

  Future<Map<String, dynamic>> purgeDueTrash() async {
    final response = await http.post(Uri.parse('$baseUrl/api/v1/trash/purge-due'), headers: _headers);
    return _decode(response);
  }

  Future<Map<String, dynamic>> statusDashboard() async {
    final response = await http.get(Uri.parse('$baseUrl/api/v1/status'), headers: _headers);
    return _decode(response);
  }

  Future<Map<String, dynamic>> createShare({
    required String fileId,
    required String versionId,
    required String expiresAt,
  }) async {
    final response = await http.post(
      Uri.parse('$baseUrl/api/v1/shares'),
      headers: _headers,
      body: jsonEncode({'file_id': fileId, 'version_id': versionId, 'expires_at': expiresAt}),
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> revokeShare(String shareId) async {
    final response = await http.post(Uri.parse('$baseUrl/api/v1/shares/$shareId/revoke'), headers: _headers);
    return _decode(response);
  }

  Future<Map<String, dynamic>> publicShare(String publicId) async {
    final response = await http.get(Uri.parse('$baseUrl/api/v1/shares/public/$publicId'));
    return _decode(response);
  }

  Future<Map<String, dynamic>> storeDedup(String hmacSha256, String fileVersionId) async {
    final response = await http.put(
      Uri.parse('$baseUrl/api/v1/dedup'),
      headers: _headers,
      body: jsonEncode({'hmac_sha256': hmacSha256, 'file_version_id': fileVersionId}),
    );
    return _decode(response);
  }

  Map<String, dynamic> _decode(http.Response response) {
    final body = response.body.isEmpty ? <String, dynamic>{} : jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode >= 400) throw ApiException(response.statusCode, body);
    return body;
  }
}

class ApiException implements Exception {
  final int status;
  final Map<String, dynamic> body;
  ApiException(this.status, this.body);

  @override
  String toString() => 'API $status: ${body['error'] ?? body}';
}
