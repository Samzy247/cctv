// Can still be overridden at build time:
//   flutter build apk --dart-define=API_BASE=https://example.com/index.php/api
const String _env = String.fromEnvironment('API_BASE');
final String apiBase =
    _env.isEmpty ? 'https://samtechconcept.com.ng/cctv/index.php/api' : _env;
