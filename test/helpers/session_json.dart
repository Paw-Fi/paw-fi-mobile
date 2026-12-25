import 'dart:convert';

/// A Supabase session as the server answers it and the app stores it. When it
/// ends is written in the token, as in a real one; [token] tells two apart.
Map<String, dynamic> sessionJson(
  String userId, {
  String token = 'first',
  Duration valid = const Duration(hours: 1),
  String? name,
}) {
  String part(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  final end = DateTime.now().add(valid).millisecondsSinceEpoch ~/ 1000;
  return {
    'access_token':
        '${part({'alg': 'HS256'})}.${part({'sub': userId, 'exp': end})}.$token',
    'refresh_token': 'refresh-$token',
    'token_type': 'bearer',
    'expires_in': valid.inSeconds,
    'user': {
      'id': userId,
      'aud': 'authenticated',
      'email': '$userId@example.com',
      'app_metadata': <String, dynamic>{},
      'user_metadata': <String, dynamic>{'full_name': ?name},
      'created_at': '2026-01-01T00:00:00Z',
    },
  };
}
