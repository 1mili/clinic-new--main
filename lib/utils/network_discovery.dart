// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:coclinic/config/app_config.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix_api_lite/utils/logs.dart';

/// Network discovery and connectivity utilities for clinic deployments.
/// 
/// This class provides automatic server discovery, connectivity checking,
/// and network troubleshooting for private clinic networks.
class NetworkDiscovery {
  static const int _defaultTimeout = 5;
  static const int _maxRetries = 3;

  /// Discover the CoClinic server on the local network
  static Future<ServerInfo?> discoverServer() async {
    Logs().i('[NetworkDiscovery] Starting server discovery...');
    
    // Try configured server first
    final configuredServer = await _checkConfiguredServer();
    if (configuredServer != null) {
      Logs().i('[NetworkDiscovery] Found configured server: $configuredServer');
      return configuredServer;
    }
    
    // Try common clinic network IPs
    final commonIPs = _getCommonClinicIPs();
    for (final ip in commonIPs) {
      final serverInfo = await _checkServerAtIP(ip);
      if (serverInfo != null) {
        Logs().i('[NetworkDiscovery] Discovered server at: $serverInfo');
        return serverInfo;
      }
    }
    
    Logs().w('[NetworkDiscovery] No server found on network');
    return null;
  }

  /// Check the configured server from app settings
  static Future<ServerInfo?> _checkConfiguredServer() async {
    try {
      final host = AppConfig.getLanServerHost();
      final port = int.parse(AppConfig.lanServerPort);
      
      final serverInfo = await _checkServerAtIP(host, port: port);
      return serverInfo;
    } catch (e) {
      Logs().w('[NetworkDiscovery] Configured server check failed', e);
      return null;
    }
  }

  /// Check if server is available at specific IP
  static Future<ServerInfo?> _checkServerAtIP(String ip, {int? port}) async {
    final checkPort = port ?? int.parse(AppConfig.lanServerPort);
    
    for (int attempt = 1; attempt <= _maxRetries; attempt++) {
      try {
        Logs().d('[NetworkDiscovery] Checking $ip:$checkPort (attempt $attempt/$_maxRetries)');
        
        final socket = await Socket.connect(ip, checkPort, 
            timeout: Duration(seconds: _defaultTimeout));
        
        socket.destroy();
        
        // Get server info via HTTP
        final client = HttpClient();
        final request = await client.getUrl(Uri.parse('http://$ip:$checkPort/health'));
        final response = await request.close();
        
        if (response.statusCode == 200) {
          return ServerInfo(
            ip: ip,
            port: checkPort,
            url: 'http://$ip:$checkPort',
            secureUrl: 'https://$ip:$checkPort',
            latency: attempt * _defaultTimeout, // Rough estimate
          );
        }
      } catch (e) {
        Logs().d('[NetworkDiscovery] Failed to connect to $ip:$checkPort: $e');
        
        if (attempt < _maxRetries) {
          await Future.delayed(Duration(seconds: 1));
        }
      }
    }
    
    return null;
  }

  /// Get common clinic network IP ranges to scan
  static List<String> _getCommonClinicIPs() {
    final baseIP = AppConfig.defaultLanServerHost.split('.').take(3).join('.');
    
    return List.generate(254, (index) => '$baseIP.${index + 1}')
        .where((ip) => ip != AppConfig.defaultLanServerHost)
        .toList();
  }

  /// Check internet connectivity
  static Future<bool> hasInternetConnection() async {
    try {
      final result = await InternetAddress.lookup('google.com');
      return result.isNotEmpty && result[0].rawAddress.isNotEmpty;
    } catch (e) {
      return false;
    }
  }

  /// Check local network connectivity
  static Future<bool> hasLocalNetworkConnection() async {
    try {
      // Try to reach the gateway
      final gateway = '192.168.1.1'; // Common gateway
      final socket = await Socket.connect(gateway, 80, 
          timeout: Duration(seconds: 2));
      socket.destroy();
      return true;
    } catch (e) {
      return false;
    }
  }

  /// Get current network interface information
  static Future<List<NetworkInterfaceInfo>> getNetworkInterfaces() async {
    final interfaces = <NetworkInterfaceInfo>[];
    
    try {
      final networkInterfaces = await NetworkInterface.list(includeLinkLocal: false);
      for (final interface in networkInterfaces) {
        for (final addr in interface.addresses) {
          if (addr.type == InternetAddressType.IPv4) {
            interfaces.add(NetworkInterfaceInfo(
              name: interface.name,
              address: addr.address,
              isWifi: interface.name.toLowerCase().contains('wi') || 
                     interface.name.toLowerCase().contains('wlan'),
            ));
          }
        }
      }
    } catch (e) {
      Logs().e('[NetworkDiscovery] Failed to get network interfaces', e);
    }
    
    return interfaces;
  }

  /// Resolve local IP address
  static Future<String?> resolveLocalIP() async {
    try {
      final interfaces = await getNetworkInterfaces();
      // Prefer WiFi interfaces
      final wifiInterface = interfaces.firstWhere(
        (i) => i.isWifi, 
        orElse: () => interfaces.first,
      );
      return wifiInterface.address;
    } catch (e) {
      Logs().e('[NetworkDiscovery] Failed to resolve local IP', e);
      return null;
    }
  }

  /// Perform comprehensive network diagnostics
  static Future<NetworkDiagnostics> runDiagnostics() async {
    Logs().i('[NetworkDiscovery] Running network diagnostics...');
    
    final diagnostics = NetworkDiagnostics();
    
    // Check network interfaces
    diagnostics.interfaces = await getNetworkInterfaces();
    diagnostics.localIP = await resolveLocalIP();
    
    // Check connectivity
    diagnostics.hasLocalNetwork = await hasLocalNetworkConnection();
    diagnostics.hasInternet = await hasInternetConnection();
    
    // Try to discover server
    diagnostics.serverInfo = await discoverServer();
    
    // Check specific ports
    diagnostics.portsStatus = await _checkPorts();
    
    Logs().i('[NetworkDiscovery] Diagnostics complete: $diagnostics');
    return diagnostics;
  }

  /// Check status of required ports
  static Future<Map<String, bool>> _checkPorts() async {
    final ports = {
      'Matrix (8008)': 8008,
      'LAN Server (8080)': 8080,
      'LAN Server HTTP (8081)': 8081,
      'Push Gateway (8082)': 8082,
    };
    
    final results = <String, bool>{};
    
    for (final entry in ports.entries) {
      try {
        final socket = await Socket.connect(
          AppConfig.getLanServerHost(), 
          entry.value, 
          timeout: Duration(seconds: 2)
        );
        socket.destroy();
        results[entry.key] = true;
      } catch (e) {
        results[entry.key] = false;
      }
    }
    
    return results;
  }
}

/// Server information
class ServerInfo {
  final String ip;
  final int port;
  final String url;
  final String secureUrl;
  final int latency;

  ServerInfo({
    required this.ip,
    required this.port,
    required this.url,
    required this.secureUrl,
    required this.latency,
  });

  @override
  String toString() => '$ip:$port (latency: ${latency}ms)';
}

/// Network interface information
class NetworkInterfaceInfo {
  final String name;
  final String address;
  final bool isWifi;

  NetworkInterfaceInfo({
    required this.name,
    required this.address,
    required this.isWifi,
  });

  @override
  String toString() => '$name: $address ${isWifi ? "(WiFi)" : ""}';
}

/// Network diagnostics results
class NetworkDiagnostics {
  List<NetworkInterfaceInfo> interfaces = [];
  String? localIP;
  bool hasLocalNetwork = false;
  bool hasInternet = false;
  ServerInfo? serverInfo;
  Map<String, bool> portsStatus = {};

  @override
  String toString() {
    return 'NetworkDiagnostics('
        'interfaces: ${interfaces.length}, '
        'localIP: $localIP, '
        'hasLocalNetwork: $hasLocalNetwork, '
        'hasInternet: $hasInternet, '
        'serverInfo: $serverInfo, '
        'portsStatus: $portsStatus'
        ')';
  }
}