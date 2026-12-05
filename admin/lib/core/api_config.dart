/// Build-time settings (`--dart-define=...` or `--dart-define-from-file=.env`).
class ApiConfig {
  ApiConfig._();

  /// Backend address, e.g. https://englishday.koreacentral.cloudapp.azure.com/api/v1
  static const baseUrl =
      String.fromEnvironment('API_BASE_URL', defaultValue: 'http://localhost:8000/api/v1');

  /// DEMO=true shows the built-in demo data instead of calling the backend.
  static const demo = bool.fromEnvironment('DEMO');
}
