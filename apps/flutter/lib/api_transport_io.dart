import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// 本机伴随服务不经过系统代理，避免本地请求被代理转发；其他地址保持原代理与TLS校验。
http.Client createApiClient() => IOClient(HttpClient()
  ..findProxy = (uri) => uri.host.toLowerCase() == 'localhost' ||
          InternetAddress.tryParse(uri.host)?.isLoopback == true
      ? 'DIRECT'
      : HttpClient.findProxyFromEnvironment(uri));
