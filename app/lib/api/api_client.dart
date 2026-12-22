import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import '../config/app_config.dart';
import 'models.dart';

class ApiClient {
  static const Duration defaultRequestTimeout = Duration(seconds: 15);
  static const Duration defaultReportTimeout = Duration(seconds: 30);

  final String baseUrl;
  final String? token;
  final http.Client _httpClient;
  final FlutterSecureStorage _storage;
  final Duration requestTimeout;
  final Duration reportTimeout;

  static const String _tokenStorageKey = AppConfig.prodDeviceTokenKey;
  static const String _baseUrlStorageKey = AppConfig.prodApiBaseUrlKey;

  ApiClient({
    required this.baseUrl,
    this.token,
    http.Client? httpClient,
    FlutterSecureStorage? storage,
    this.requestTimeout = defaultRequestTimeout,
    this.reportTimeout = defaultReportTimeout,
  })  : _httpClient = httpClient ?? http.Client(),
        _storage = storage ?? const FlutterSecureStorage();

  Future<void> saveToken(String token) async {
    await _storage.write(key: _tokenStorageKey, value: token);
  }

  Future<String?> getToken() async {
    return await _storage.read(key: _tokenStorageKey);
  }

  Future<void> saveBaseUrl(String url) async {
    await _storage.write(key: _baseUrlStorageKey, value: url);
  }

  Future<String?> getStoredBaseUrl() async {
    return await _storage.read(key: _baseUrlStorageKey);
  }

  Future<Map<String, String>> _buildHeaders() async {
    final effectiveToken = (token != null && token!.trim().isNotEmpty)
        ? token!.trim()
        : await getToken();
    return {
      'Content-Type': 'application/json',
      if (effectiveToken != null && effectiveToken.isNotEmpty)
        'Authorization': 'Bearer $effectiveToken',
    };
  }

  Never _handleError(http.Response response) {
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final err = body['error'] as Map<String, dynamic>?;
      if (err != null) {
        throw ApiException(
          code: err['code'] as String? ?? 'UNKNOWN_ERROR',
          message: err['message'] as String? ?? 'An unexpected error occurred.',
          requestId: err['requestId'] as String?,
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      if (e is ApiException) rethrow;
    }

    throw ApiException(
      code: 'HTTP_${response.statusCode}',
      message: 'Server returned HTTP ${response.statusCode}: ${response.reasonPhrase}',
      statusCode: response.statusCode,
    );
  }

  Future<WorkStatus> getStatus() async {
    final uri = Uri.parse('$baseUrl/api/v1/status');
    final headers = await _buildHeaders();
    final response =
        await _httpClient.get(uri, headers: headers).timeout(requestTimeout);

    if (response.statusCode == 200) {
      return WorkStatus.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
    }
    _handleError(response);
  }

  Future<WorkStatus> getLiveStatus() async {
    final uri = Uri.parse('$baseUrl/api/v1/live');
    final headers = await _buildHeaders();
    final response =
        await _httpClient.get(uri, headers: headers).timeout(requestTimeout);

    if (response.statusCode == 200) {
      return WorkStatus.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
    }
    if (response.statusCode == 404) {
      return getStatus();
    }
    _handleError(response);
  }

  Future<WorkStatus> clockIn({
    required String requestId,
    String source = 'flutter_app',
    int? offsetMinutes,
    String location = 'remote',
    int? targetMinutes,
  }) async {
    final uri = Uri.parse('$baseUrl/api/v1/clock-in');
    final headers = await _buildHeaders();
    final body = jsonEncode({
      'requestId': requestId,
      'source': source,
      'location': location,
      if (offsetMinutes != null) 'offsetMinutes': offsetMinutes,
      if (targetMinutes != null) 'targetMinutes': targetMinutes,
    });

    final response = await _httpClient
        .post(uri, headers: headers, body: body)
        .timeout(requestTimeout);
    if (response.statusCode == 200) {
      return WorkStatus.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
    }
    _handleError(response);
  }

  Future<WorkStatus> updateShiftTarget({
    int? deltaMinutes,
    int? targetMinutes,
    bool clearTarget = false,
  }) async {
    final uri = Uri.parse('$baseUrl/api/v1/shift/target');
    final headers = await _buildHeaders();
    final payload = <String, dynamic>{};
    if (clearTarget) {
      payload['targetMinutes'] = null;
    } else if (deltaMinutes != null) {
      payload['deltaMinutes'] = deltaMinutes;
    } else if (targetMinutes != null) {
      payload['targetMinutes'] = targetMinutes;
    } else {
      throw ArgumentError(
        'Provide deltaMinutes, targetMinutes, or clearTarget: true.',
      );
    }

    final response = await _httpClient
        .patch(
          uri,
          headers: headers,
          body: jsonEncode(payload),
        )
        .timeout(requestTimeout);
    if (response.statusCode == 200) {
      return WorkStatus.fromJson(
        jsonDecode(response.body) as Map<String, dynamic>,
      );
    }
    _handleError(response);
  }

  Future<WorkStatus> clockOut({
    required String requestId,
    String source = 'flutter_app',
    int? offsetMinutes,
  }) async {
    final uri = Uri.parse('$baseUrl/api/v1/clock-out');
    final headers = await _buildHeaders();
    final payload = <String, dynamic>{
      'requestId': requestId,
      'source': source,
      if (offsetMinutes != null) 'offsetMinutes': offsetMinutes,
    };
    final body = jsonEncode(payload);

    final response = await _httpClient
        .post(uri, headers: headers, body: body)
        .timeout(requestTimeout);
    if (response.statusCode == 200) {
      return WorkStatus.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
    }
    _handleError(response);
  }

  Future<List<TrackingEvent>> getEvents({
    required DateTime from,
    required DateTime to,
  }) async {
    final uri = Uri.parse('$baseUrl/api/v1/events').replace(queryParameters: {
      'from': from.toUtc().toIso8601String(),
      'to': to.toUtc().toIso8601String(),
    });
    final headers = await _buildHeaders();
    final response =
        await _httpClient.get(uri, headers: headers).timeout(requestTimeout);

    if (response.statusCode == 200) {
      final list = jsonDecode(response.body) as List<dynamic>;
      return list
          .map((item) => TrackingEvent.fromJson(item as Map<String, dynamic>))
          .toList();
    }
    _handleError(response);
  }

  Future<UndoResult> undo({
    required String eventId,
    required String requestId,
  }) async {
    final uri = Uri.parse('$baseUrl/api/v1/undo');
    final headers = await _buildHeaders();
    final body = jsonEncode({
      'eventId': eventId,
      'requestId': requestId,
    });

    final response = await _httpClient
        .post(uri, headers: headers, body: body)
        .timeout(requestTimeout);
    if (response.statusCode == 200) {
      return UndoResult.fromJson(
        jsonDecode(response.body) as Map<String, dynamic>,
      );
    }
    _handleError(response);
  }

  static String _formatDateYmd(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static String sanitizeReportFilename(
    String? raw, {
    String fallback = 'work-hours-report.xlsx',
  }) {
    if (raw == null) return fallback;
    final segment = raw.split(RegExp(r'[/\\]')).last.trim();
    if (segment.isEmpty ||
        segment == '.' ||
        segment == '..' ||
        segment.contains('..')) {
      return fallback;
    }
    final safe = segment.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    if (safe.isEmpty || safe.startsWith('.')) {
      return fallback;
    }
    return safe;
  }

  Future<({Uint8List bytes, String filename, double totalHours, int totalShifts})> generateReport({
    DateTime? startDate,
    DateTime? endDate,
    String format = 'xlsx',
    String preset = 'full',
    List<Map<String, dynamic>>? plannedShifts,
  }) async {
    final uri = Uri.parse('$baseUrl/api/v1/reports/generate');
    final headers = await _buildHeaders();
    final Map<String, dynamic> payload = {
      'format': format,
      'preset': preset,
    };
    if (startDate != null) {
      payload['startDate'] = _formatDateYmd(startDate);
    }
    if (endDate != null) {
      payload['endDate'] = _formatDateYmd(endDate);
    }
    if (plannedShifts != null) {
      payload['plannedShifts'] = plannedShifts;
    }

    final response = await _httpClient
        .post(
          uri,
          headers: headers,
          body: jsonEncode(payload),
        )
        .timeout(reportTimeout);
    if (response.statusCode == 200) {
      final cd = response.headers['content-disposition'] ?? '';
      final fnMatch = RegExp(r'filename="([^"]+)"').firstMatch(cd);
      final defaultName = format == 'docx'
          ? 'zalaczniki-umowa-zlecenie.docx'
          : 'work-hours-report.xlsx';
      final filename = sanitizeReportFilename(
        fnMatch?.group(1),
        fallback: defaultName,
      );
      final totalHours = double.tryParse(response.headers['x-total-hours'] ?? '0') ?? 0.0;
      final totalShifts = int.tryParse(response.headers['x-total-shifts'] ?? '0') ?? 0;

      return (
        bytes: response.bodyBytes,
        filename: filename,
        totalHours: totalHours,
        totalShifts: totalShifts,
      );
    }
    _handleError(response);
  }

  Future<Map<String, dynamic>?> getLatestReport() async {
    final uri = Uri.parse('$baseUrl/api/v1/reports/latest');
    final headers = await _buildHeaders();
    final response =
        await _httpClient.get(uri, headers: headers).timeout(requestTimeout);
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }
    if (response.statusCode == 404) {
      return null;
    }
    _handleError(response);
  }

  Future<Map<String, dynamic>> getContractProfile() async {
    final uri = Uri.parse('$baseUrl/api/v1/reports/contract-profile');
    final headers = await _buildHeaders();
    final response =
        await _httpClient.get(uri, headers: headers).timeout(requestTimeout);
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }
    _handleError(response);
  }

  Future<Uint8List> downloadReport(String filename) async {
    final encoded = Uri.encodeComponent(filename);
    final uri = Uri.parse('$baseUrl/api/v1/reports/download/$encoded');
    final headers = await _buildHeaders();
    final response =
        await _httpClient.get(uri, headers: headers).timeout(reportTimeout);
    if (response.statusCode == 200) {
      return response.bodyBytes;
    }
    _handleError(response);
  }

  Future<ForecastResponse> forecastMonth({
    required String month,
    ForecastStrategy strategy = ForecastStrategy.habit,
    int roundingMinutes = 60,
    List<String> excludedDates = const [],
    Map<String, int> pinnedShifts = const {},
  }) async {
    final uri = Uri.parse('$baseUrl/api/v1/forecast/month');
    final headers = await _buildHeaders();
    final body = jsonEncode({
      'month': month,
      'strategy': strategy.toApiString(),
      'roundingMinutes': roundingMinutes,
      'excludedDates': excludedDates,
      'pinnedShifts': pinnedShifts,
    });

    final response = await _httpClient
        .post(uri, headers: headers, body: body)
        .timeout(requestTimeout);
    if (response.statusCode == 200) {
      return ForecastResponse.fromJson(
        jsonDecode(response.body) as Map<String, dynamic>,
      );
    }
    _handleError(response);
  }

  Future<SavedMonthlyPlan?> getMonthlyPlan(String month) async {
    final encoded = Uri.encodeComponent(month);
    final uri = Uri.parse('$baseUrl/api/v1/forecast/plan/$encoded');
    final headers = await _buildHeaders();
    final response =
        await _httpClient.get(uri, headers: headers).timeout(requestTimeout);
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      if (decoded == null) return null;
      return SavedMonthlyPlan.fromJson(decoded as Map<String, dynamic>);
    }
    _handleError(response);
  }

  Future<ForecastResponse> saveMonthlyPlan({
    required String month,
    required ForecastStrategy strategy,
    required int roundingMinutes,
    required List<String> excludedDates,
    required Map<String, int> pinnedShifts,
    List<Map<String, dynamic>> baselinePlan = const [],
    String? submittedAtUtc,
  }) async {
    final encoded = Uri.encodeComponent(month);
    final uri = Uri.parse('$baseUrl/api/v1/forecast/plan/$encoded');
    final headers = await _buildHeaders();
    final body = jsonEncode({
      'strategy': strategy.toApiString(),
      'roundingMinutes': roundingMinutes,
      'excludedDates': excludedDates,
      'pinnedShifts': pinnedShifts,
      'baselinePlan': baselinePlan,
      if (submittedAtUtc != null) 'submittedAtUtc': submittedAtUtc,
    });

    final response = await _httpClient
        .put(uri, headers: headers, body: body)
        .timeout(requestTimeout);
    if (response.statusCode == 200) {
      return ForecastResponse.fromJson(
        jsonDecode(response.body) as Map<String, dynamic>,
      );
    }
    _handleError(response);
  }

  Future<({ForecastWidgetSnapshot? snapshot, String? etag, bool notModified})>
      getWidgetForecast({String? ifNoneMatch}) async {
    final uri = Uri.parse('$baseUrl/api/v1/forecast/widget');
    final headers = await _buildHeaders();
    if (ifNoneMatch != null && ifNoneMatch.isNotEmpty) {
      headers['If-None-Match'] = ifNoneMatch;
    }

    final response =
        await _httpClient.get(uri, headers: headers).timeout(requestTimeout);
    final etag = response.headers['etag'];
    if (response.statusCode == 304) {
      return (snapshot: null, etag: etag ?? ifNoneMatch, notModified: true);
    }
    if (response.statusCode == 200) {
      return (
        snapshot: ForecastWidgetSnapshot.fromJson(
          jsonDecode(response.body) as Map<String, dynamic>,
        ),
        etag: etag,
        notModified: false,
      );
    }
    _handleError(response);
  }

  Future<SwitchLocationResult> switchLocation({
    required String requestId,
    required String newLocation,
    int commuteMinutes = 0,
    String source = 'flutter_app',
  }) async {
    final uri = Uri.parse('$baseUrl/api/v1/shift/switch-location');
    final headers = await _buildHeaders();
    final body = jsonEncode({
      'requestId': requestId,
      'source': source,
      'newLocation': newLocation,
      'commuteMinutes': commuteMinutes,
    });

    final response = await _httpClient
        .post(uri, headers: headers, body: body)
        .timeout(requestTimeout);
    if (response.statusCode == 200) {
      return SwitchLocationResult.fromJson(
        jsonDecode(response.body) as Map<String, dynamic>,
      );
    }
    _handleError(response);
  }

  Future<ContractProfile> getContractProfileModel() async {
    final raw = await getContractProfile();
    return ContractProfile.fromJson(raw);
  }

  Future<ContractProfile> updateContractProfile(ContractProfile profile) async {
    final uri = Uri.parse('$baseUrl/api/v1/reports/contract-profile');
    final headers = await _buildHeaders();
    final response = await _httpClient
        .put(uri, headers: headers, body: jsonEncode(profile.toJson()))
        .timeout(requestTimeout);
    if (response.statusCode == 200) {
      return ContractProfile.fromJson(
        jsonDecode(response.body) as Map<String, dynamic>,
      );
    }
    _handleError(response);
  }

  Future<Uint8List?> getSignatureAsset() async {
    final uri = Uri.parse('$baseUrl/api/v1/reports/assets/signature');
    final headers = await _buildHeaders();
    final response =
        await _httpClient.get(uri, headers: headers).timeout(requestTimeout);
    if (response.statusCode == 200) {
      return response.bodyBytes;
    }
    if (response.statusCode == 404) {
      return null;
    }
    _handleError(response);
  }

  Future<ContractAssetMeta> uploadSignatureAsset(Uint8List pngBytes) async {
    final uri = Uri.parse('$baseUrl/api/v1/reports/assets/signature');
    final headers = await _buildHeaders();
    headers['Content-Type'] = 'image/png';
    final response = await _httpClient
        .put(uri, headers: headers, body: pngBytes)
        .timeout(reportTimeout);
    if (response.statusCode == 200) {
      return ContractAssetMeta.fromJson(
        jsonDecode(response.body) as Map<String, dynamic>,
      );
    }
    _handleError(response);
  }

  Future<Uint8List?> getTemplateAsset() async {
    final uri = Uri.parse('$baseUrl/api/v1/reports/assets/template');
    final headers = await _buildHeaders();
    final response =
        await _httpClient.get(uri, headers: headers).timeout(reportTimeout);
    if (response.statusCode == 200) {
      return response.bodyBytes;
    }
    if (response.statusCode == 404) {
      return null;
    }
    _handleError(response);
  }

  Future<ContractAssetMeta> uploadTemplateAsset(Uint8List docxBytes) async {
    final uri = Uri.parse('$baseUrl/api/v1/reports/assets/template');
    final headers = await _buildHeaders();
    headers['Content-Type'] = AppConfig.docxMimeType;
    final response = await _httpClient
        .put(uri, headers: headers, body: docxBytes)
        .timeout(reportTimeout);
    if (response.statusCode == 200) {
      return ContractAssetMeta.fromJson(
        jsonDecode(response.body) as Map<String, dynamic>,
      );
    }
    _handleError(response);
  }
}
