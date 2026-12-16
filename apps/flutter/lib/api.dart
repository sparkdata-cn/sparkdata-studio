import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'api_transport.dart' if (dart.library.io) 'api_transport_io.dart';
import 'state/session_lease_stub.dart'
    if (dart.library.js_interop) 'state/session_lease_web.dart'
    show readStudioSessionToken;

typedef JsonMap = Map<String, dynamic>;

class ApiFailure implements Exception {
  final String message;
  final String code;
  final JsonMap? upgradePrompt;
  ApiFailure(this.message, {this.code = '', this.upgradePrompt});
  @override
  String toString() => message;
}

class Api {
  final http.Client _client;
  final String? _baseUrl;
  final bool remote, owner;
  final Set<String> capabilities;
  Api(
      {http.Client? client,
      String? baseUrl,
      this.remote = false,
      this.owner = true,
      Set<String> capabilities = const {}})
      : _client = client ?? createApiClient(),
        _baseUrl = baseUrl,
        capabilities = Set.unmodifiable(capabilities);
  bool allows(String capability) =>
      !remote || owner || capabilities.contains(capability);
  bool get canUseAgent =>
      owner &&
      const [
        'agent.use',
        'market.read',
        'market.write',
        'research.read',
        'research.run',
        'watch.read',
        'watch.write'
      ].every(allows);
  String get base {
    if (_baseUrl != null) return _baseUrl;
    const configured = String.fromEnvironment('API_BASE_URL');
    if (configured.isNotEmpty) return configured;
    return kIsWeb ? Uri.base.origin : 'http://127.0.0.1:8787';
  }

  Future<JsonMap> request(String path,
      {String method = 'GET', Object? body}) async {
    try {
      final uri = Uri.parse('$base$path');
      final request = http.Request(method, uri);
      final sessionTok = readStudioSessionToken();
      if (sessionTok.isNotEmpty) {
        request.headers['X-Studio-Session'] = sessionTok;
      }
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      final streamed =
          await _client.send(request).timeout(const Duration(seconds: 150));
      final response = await http.Response.fromStream(streamed)
          .timeout(const Duration(seconds: 150));
      final value = jsonDecode(response.body);
      if (value is! JsonMap) throw ApiFailure('服务响应不是有效的数据对象');
      if (response.statusCode >= 400) {
        final errObj = value['error'] is JsonMap ? value['error'] as JsonMap : null;
        final rawPrompt = errObj?['upgrade_prompt'];
        throw ApiFailure(
          '${errObj?['message'] ?? '暂时没有完成，请稍后重试'}',
          code: '${errObj?['code'] ?? ''}',
          upgradePrompt: rawPrompt is JsonMap ? Map<String, dynamic>.from(rawPrompt) : null,
        );
      }
      return value;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw ApiFailure('暂时没有连接上，请稍后重试。若刚才在保存记录，请刷新后查看，避免重复填写。');
    }
  }

  Future<JsonMap> analysis(String symbol, String adjustment,
          {bool refresh = false}) =>
      request('/api/v1/analysis?${Uri(queryParameters: {
            'symbol': symbol,
            'adjustment': adjustment,
            'refresh': '$refresh',
          }).query}');
  void close() => _client.close();
}

List<JsonMap> objects(dynamic value) =>
    value is List ? value.whereType<JsonMap>().toList() : <JsonMap>[];

String display(dynamic value, {int digits = 2}) {
  if (value == null) return '—';
  final number = double.tryParse('$value');
  return number == null ? '$value' : number.toStringAsFixed(digits);
}

String dateText(dynamic value) {
  final raw = '$value';
  final parsed = DateTime.tryParse(raw);
  if (parsed == null) return '—';
  if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw)) {
    return parsed.toIso8601String().startsWith('${raw}T') ? raw : '—';
  }
  final china = parsed.toUtc().add(const Duration(hours: 8));
  return '${china.year}-${china.month.toString().padLeft(2, '0')}-${china.day.toString().padLeft(2, '0')} '
      '${china.hour.toString().padLeft(2, '0')}:${china.minute.toString().padLeft(2, '0')}';
}

String stateLabel(dynamic state) =>
    const {
      'supportive': '改善线索',
      'adverse': '偏弱线索',
      'mixed': '中性 / 分歧',
      'unavailable': '资料不足',
      'available': '可用',
      'insufficient_history': '样本不足',
      'stale': '行情已过期',
      'missing': '缺数据',
      'partial': '部分可用',
      'disabled': '未启用',
      'error': '读取失败',
      'empty': '当前无结果',
      'enabled': '已启用',
      'invalid_time': '时间无效',
      'ok': '已取得',
      'pending': '待开始',
      'running': '进行中',
      'complete': '已完成',
      'incomplete': '部分完成',
      'failed': '失败',
      'corporate_action_pending': '等待送转后行情',
    }[state] ??
    '$state';

String price(dynamic value) => value == null ? "—" : value.toString();

// 只做代码格式转换，证券身份与交易范围仍由服务端校验。
String stockSymbol(String value) {
  final code = value.trim().toUpperCase();
  if (RegExp(r'^[沪深京]\d{6}$').hasMatch(code))
    return '${{
      '沪': 'XSHG',
      '深': 'XSHE',
      '京': 'XBSE'
    }[code[0]]}:${code.substring(1)}';
  if (!RegExp(r'^\d{6}$').hasMatch(code)) return code;
  return '${code.startsWith('92') || code.startsWith(RegExp(r'[48]')) ? 'XBSE' : code.startsWith(RegExp(r'[569]')) ? 'XSHG' : 'XSHE'}:$code';
}
