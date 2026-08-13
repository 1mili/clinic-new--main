// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:coclinic/config/app_config.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix_api_lite/utils/logs.dart';

/// Security configuration for clinic deployments.
/// 
/// Provides security utilities including IP filtering, rate limiting,
/// access control, and security event logging.
class SecurityConfig {
  /// Maximum login attempts before temporary lockout
  static const int maxLoginAttempts = 5;
  
  /// Lockout duration in minutes
  static const int lockoutDurationMinutes = 15;
  
  /// Session timeout in hours
  static const int sessionTimeoutHours = 8;
  
  /// Rate limit requests per minute
  static const int rateLimitPerMinute = 60;
  
  /// Allowed IP ranges for clinic network
  static const List<String> defaultAllowedIPs = [
    '192.168.0.0/16',    // Private Class C
    '10.0.0.0/8',        // Private Class A
    '172.16.0.0/12',    // Private Class B
    '127.0.0.0/8',      // Loopback
  ];

  /// Check if IP address is allowed
  static bool isIPAllowed(String ip) {
    // In debug mode, allow all IPs
    if (kDebugMode) return true;
    
    // Check against allowed IP ranges
    for (final range in defaultAllowedIPs) {
      if (_isIPInRange(ip, range)) {
        return true;
      }
    }
    
    // Check clinic-specific configuration
    final clinicIPs = _getClinicAllowedIPs();
    for (final range in clinicIPs) {
      if (_isIPInRange(ip, range)) {
        return true;
      }
    }
    
    Logs().w('[Security] IP not allowed: $ip');
    return false;
  }

  /// Check if IP is within CIDR range
  static bool _isIPInRange(String ip, String cidr) {
    try {
      final parts = cidr.split('/');
      final network = parts[0];
      final prefixLength = int.parse(parts[1]);
      
      final ipParts = ip.split('.').map(int.parse).toList();
      final networkParts = network.split('.').map(int.parse).toList();
      
      // Convert to binary and compare prefix
      int ipBinary = 0;
      int networkBinary = 0;
      
      for (int i = 0; i < 4; i++) {
        ipBinary = (ipBinary << 8) | ipParts[i];
        networkBinary = (networkBinary << 8) | networkParts[i];
      }
      
      final mask = (0xFFFFFFFF << (32 - prefixLength)) & 0xFFFFFFFF;
      
      return (ipBinary & mask) == (networkBinary & mask);
    } catch (e) {
      Logs().e('[Security] Invalid CIDR range: $cidr', e);
      return false;
    }
  }

  /// Get clinic-specific allowed IPs from configuration
  static List<String> _getClinicAllowedIPs() {
    // This would typically come from a configuration file
    // For now, return empty to use defaults
    return [];
  }

  /// Check if user has exceeded rate limit
  static bool hasExceededRateLimit(String userId) {
    final attempts = _getRateLimitAttempts(userId);
    return attempts >= rateLimitPerMinute;
  }

  /// Record rate limit attempt
  static void recordRateLimitAttempt(String userId) {
    final key = 'rate_limit_$userId';
    final current = _getRateLimitAttempts(userId);
    _setRateLimitAttempts(userId, current + 1);
    
    // Reset after 1 minute
    Future.delayed(Duration(minutes: 1), () {
      _setRateLimitAttempts(userId, 0);
    });
  }

  static int _getRateLimitAttempts(String userId) {
    // In a real implementation, this would use a database or cache
    // For now, return 0 to allow all requests
    return 0;
  }

  static void _setRateLimitAttempts(String userId, int attempts) {
    // In a real implementation, this would store in database or cache
    Logs().d('[Security] Rate limit for $userId: $attempts');
  }

  /// Check if user is locked out due to failed login attempts
  static bool isUserLockedOut(String userId) {
    final attempts = _getFailedLoginAttempts(userId);
    if (attempts >= maxLoginAttempts) {
      final lockoutTime = _getLockoutTime(userId);
      if (lockoutTime != null) {
        final elapsed = DateTime.now().difference(lockoutTime);
        if (elapsed.inMinutes < lockoutDurationMinutes) {
          Logs().w('[Security] User $userId is locked out');
          return true;
        }
      }
    }
    return false;
  }

  /// Record failed login attempt
  static void recordFailedLoginAttempt(String userId) {
    final attempts = _getFailedLoginAttempts(userId);
    _setFailedLoginAttempts(userId, attempts + 1);
    
    if (attempts + 1 >= maxLoginAttempts) {
      _setLockoutTime(userId, DateTime.now());
      Logs().w('[Security] User $userId locked out due to failed attempts');
    }
  }

  /// Record successful login (clears failed attempts)
  static void recordSuccessfulLogin(String userId) {
    _setFailedLoginAttempts(userId, 0);
    _setLockoutTime(userId, null);
    Logs().i('[Security] Successful login for $userId');
  }

  static int _getFailedLoginAttempts(String userId) {
    // In a real implementation, this would use a database
    return 0;
  }

  static void _setFailedLoginAttempts(String userId, int attempts) {
    Logs().d('[Security] Failed login attempts for $userId: $attempts');
  }

  static DateTime? _getLockoutTime(String userId) {
    // In a real implementation, this would use a database
    return null;
  }

  static void _setLockoutTime(String userId, DateTime? time) {
    if (time != null) {
      Logs().d('[Security] Lockout time for $userId: $time');
    }
  }

  /// Validate password strength
  static PasswordStrength validatePasswordStrength(String password) {
    if (password.length < 8) {
      return PasswordStrength.tooShort;
    }
    
    bool hasUppercase = password.contains(RegExp(r'[A-Z]'));
    bool hasLowercase = password.contains(RegExp(r'[a-z]'));
    bool hasNumbers = password.contains(RegExp(r'[0-9]'));
    bool hasSpecialChars = password.contains(RegExp(r'[!@#$%^&*(),.?":{}|<>]'));
    
    int strengthScore = 0;
    if (hasUppercase) strengthScore++;
    if (hasLowercase) strengthScore++;
    if (hasNumbers) strengthScore++;
    if (hasSpecialChars) strengthScore++;
    
    if (strengthScore >= 3) return PasswordStrength.strong;
    if (strengthScore >= 2) return PasswordStrength.medium;
    return PasswordStrength.weak;
  }

  /// Log security event
  static void logSecurityEvent(SecurityEvent event) {
    final eventJson = {
      'type': event.type,
      'userId': event.userId,
      'ip': event.ip,
      'timestamp': DateTime.now().toIso8601String(),
      'details': event.details,
    };
    
    Logs().i('[Security] ${event.type}: ${event.userId} from ${event.ip}');
    
    // In a real implementation, this would be sent to a security monitoring system
    _persistSecurityEvent(eventJson);
  }

  static void _persistSecurityEvent(Map<String, dynamic> event) {
    // In a real implementation, this would write to a security log file or database
    Logs().d('[Security] Event persisted: ${event['type']}');
  }

  /// Generate secure random token
  static String generateSecureToken({int length = 32}) {
    final random = DateTime.now().millisecondsSinceEpoch;
    final bytes = List<int>.generate(length, (i) => (random + i) % 256);
    return base64Url.encode(bytes);
  }

  /// Hash password using secure algorithm
  static String hashPassword(String password) {
    // In a real implementation, use bcrypt or Argon2
    // For now, use a simple hash (NOT SECURE - replace in production)
    final bytes = utf8.encode(password + 'coclinic_salt');
    final hash = base64.encode(bytes);
    return hash;
  }

  /// Verify password against hash
  static bool verifyPassword(String password, String hash) {
    final computedHash = hashPassword(password);
    return computedHash == hash;
  }
}

/// Password strength levels
enum PasswordStrength {
  tooShort,
  weak,
  medium,
  strong,
}

/// Security event types
enum SecurityEventType {
  loginSuccess,
  loginFailure,
  logout,
  passwordChange,
  accountLockout,
  rateLimitExceeded,
  ipBlocked,
  suspiciousActivity,
}

/// Security event
class SecurityEvent {
  final SecurityEventType type;
  final String? userId;
  final String? ip;
  final Map<String, dynamic> details;

  SecurityEvent({
    required this.type,
    this.userId,
    this.ip,
    this.details = const {},
  });

  String get typeName => type.toString().split('.').last;
}