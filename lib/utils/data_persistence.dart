// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:matrix/matrix_api_lite/utils/logs.dart';

/// Data persistence utilities for clinic deployments.
/// 
/// Handles secure data storage, backup management, and data recovery
/// for CoClinic applications in clinic environments.
class DataPersistence {
  static const String _dataDirectoryName = 'coclinic_data';
  static const String _backupDirectoryName = 'backups';
  static const String _logsDirectoryName = 'logs';
  
  /// Get the main data directory for the application
  static Future<Directory> getDataDirectory() async {
    final baseDir = await getApplicationDocumentsDirectory();
    final dataDir = Directory('${baseDir.path}/$_dataDirectoryName');
    
    if (!await dataDir.exists()) {
      await dataDir.create(recursive: true);
      Logs().i('[DataPersistence] Created data directory: ${dataDir.path}');
    }
    
    return dataDir;
  }

  /// Get the backup directory
  static Future<Directory> getBackupDirectory() async {
    final dataDir = await getDataDirectory();
    final backupDir = Directory('${dataDir.path}/$_backupDirectoryName');
    
    if (!await backupDir.exists()) {
      await backupDir.create(recursive: true);
      Logs().i('[DataPersistence] Created backup directory: ${backupDir.path}');
    }
    
    return backupDir;
  }

  /// Get the logs directory
  static Future<Directory> getLogsDirectory() async {
    final dataDir = await getDataDirectory();
    final logsDir = Directory('${dataDir.path}/$_logsDirectoryName');
    
    if (!await logsDir.exists()) {
      await logsDir.create(recursive: true);
      Logs().i('[DataPersistence] Created logs directory: ${logsDir.path}');
    }
    
    return logsDir;
  }

  /// Save data to a file
  static Future<void> saveData(String filename, Map<String, dynamic> data) async {
    try {
      final dataDir = await getDataDirectory();
      final file = File('${dataDir.path}/$filename');
      
      final jsonString = jsonEncode(data);
      await file.writeAsString(jsonString);
      
      Logs().i('[DataPersistence] Saved data to $filename');
    } catch (e) {
      Logs().e('[DataPersistence] Failed to save data to $filename', e);
      rethrow;
    }
  }

  /// Load data from a file
  static Future<Map<String, dynamic>?> loadData(String filename) async {
    try {
      final dataDir = await getDataDirectory();
      final file = File('${dataDir.path}/$filename');
      
      if (!await file.exists()) {
        Logs().d('[DataPersistence] File not found: $filename');
        return null;
      }
      
      final jsonString = await file.readAsString();
      final data = jsonDecode(jsonString) as Map<String, dynamic>;
      
      Logs().i('[DataPersistence] Loaded data from $filename');
      return data;
    } catch (e) {
      Logs().e('[DataPersistence] Failed to load data from $filename', e);
      return null;
    }
  }

  /// Create a backup of all application data
  static Future<String> createBackup() async {
    try {
      final backupDir = await getBackupDirectory();
      final timestamp = DateTime.now().toIso8601String().replaceAll(':', '-');
      final backupFileName = 'coclinic_backup_$timestamp.json';
      final backupFile = File('${backupDir.path}/$backupFileName');
      
      // Collect all data
      final backupData = <String, dynamic>{
        'timestamp': DateTime.now().toIso8601String(),
        'version': '1.0.0',
        'data': {},
      };
      
      // Backup user data
      final userData = await _collectUserData();
      if (userData != null) {
        backupData['data']['users'] = userData;
      }
      
      // Backup settings
      final settingsData = await _collectSettingsData();
      if (settingsData != null) {
        backupData['data']['settings'] = settingsData;
      }
      
      // Write backup file
      final jsonString = jsonEncode(backupData);
      await backupFile.writeAsString(jsonString);
      
      Logs().i('[DataPersistence] Created backup: $backupFileName');
      
      // Clean old backups (keep last 10)
      await _cleanOldBackups(backupDir, 10);
      
      return backupFile.path;
    } catch (e) {
      Logs().e('[DataPersistence] Failed to create backup', e);
      rethrow;
    }
  }

  /// Restore data from a backup
  static Future<bool> restoreBackup(String backupPath) async {
    try {
      final backupFile = File(backupPath);
      if (!await backupFile.exists()) {
        Logs().e('[DataPersistence] Backup file not found: $backupPath');
        return false;
      }
      
      final jsonString = await backupFile.readAsString();
      final backupData = jsonDecode(jsonString) as Map<String, dynamic>;
      
      // Restore user data
      if (backupData['data'] != null && backupData['data']['users'] != null) {
        await _restoreUserData(backupData['data']['users'] as Map<String, dynamic>);
      }
      
      // Restore settings
      if (backupData['data'] != null && backupData['data']['settings'] != null) {
        await _restoreSettingsData(backupData['data']['settings'] as Map<String, dynamic>);
      }
      
      Logs().i('[DataPersistence] Restored backup from: $backupPath');
      return true;
    } catch (e) {
      Logs().e('[DataPersistence] Failed to restore backup', e);
      return false;
    }
  }

  /// Get list of available backups
  static Future<List<BackupInfo>> getAvailableBackups() async {
    try {
      final backupDir = await getBackupDirectory();
      final files = await backupDir.list().toList();
      
      final backups = <BackupInfo>[];
      for (final file in files) {
        if (file is File && file.path.endsWith('.json')) {
          final stat = await file.stat();
          final backupData = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
          
          backups.add(BackupInfo(
            path: file.path,
            filename: file.path.split(Platform.pathSeparator).last,
            timestamp: DateTime.parse(backupData['timestamp'] as String),
            size: stat.size,
            version: backupData['version'] as String?,
          ));
        }
      }
      
      // Sort by timestamp, newest first
      backups.sort((a, b) => b.timestamp.compareTo(a.timestamp));
      
      return backups;
    } catch (e) {
      Logs().e('[DataPersistence] Failed to get available backups', e);
      return [];
    }
  }

  /// Delete a backup
  static Future<bool> deleteBackup(String backupPath) async {
    try {
      final file = File(backupPath);
      if (await file.exists()) {
        await file.delete();
        Logs().i('[DataPersistence] Deleted backup: $backupPath');
        return true;
      }
      return false;
    } catch (e) {
      Logs().e('[DataPersistence] Failed to delete backup', e);
      return false;
    }
  }

  /// Collect user data for backup
  static Future<Map<String, dynamic>?> _collectUserData() async {
    // In a real implementation, this would collect user-specific data
    // For now, return empty map
    return {};
  }

  /// Collect settings data for backup
  static Future<Map<String, dynamic>?> _collectSettingsData() async {
    // In a real implementation, this would collect app settings
    // For now, return empty map
    return {};
  }

  /// Restore user data from backup
  static Future<void> _restoreUserData(Map<String, dynamic> userData) async {
    // In a real implementation, this would restore user data
    Logs().i('[DataPersistence] Restored user data');
  }

  /// Restore settings data from backup
  static Future<void> _restoreSettingsData(Map<String, dynamic> settingsData) async {
    // In a real implementation, this would restore settings
    Logs().i('[DataPersistence] Restored settings data');
  }

  /// Clean old backups, keeping only the specified number
  static Future<void> _cleanOldBackups(Directory backupDir, int keepCount) async {
    try {
      final files = await backupDir.list().toList();
      final backupFiles = files.whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .toList();
      
      // Sort by modification time, oldest first
      backupFiles.sort((a, b) => a.statSync().modified.compareTo(b.statSync().modified));
      
      // Delete old backups beyond keepCount
      final toDelete = backupFiles.take(backupFiles.length - keepCount);
      for (final file in toDelete) {
        await file.delete();
        Logs().d('[DataPersistence] Deleted old backup: ${file.path}');
      }
    } catch (e) {
      Logs().e('[DataPersistence] Failed to clean old backups', e);
    }
  }

  /// Export data to external location
  static Future<String> exportData(String exportPath) async {
    try {
      final backupPath = await createBackup();
      final backupFile = File(backupPath);
      final exportFile = File(exportPath);
      
      await backupFile.copy(exportPath);
      
      Logs().i('[DataPersistence] Exported data to: $exportPath');
      return exportPath;
    } catch (e) {
      Logs().e('[DataPersistence] Failed to export data', e);
      rethrow;
    }
  }

  /// Import data from external location
  static Future<bool> importData(String importPath) async {
    try {
      return await restoreBackup(importPath);
    } catch (e) {
      Logs().e('[DataPersistence] Failed to import data', e);
      return false;
    }
  }

  /// Get storage usage statistics
  static Future<StorageStats> getStorageStats() async {
    try {
      final dataDir = await getDataDirectory();
      final backupDir = await getBackupDirectory();
      final logsDir = await getLogsDirectory();
      
      int dataSize = 0;
      int backupSize = 0;
      int logsSize = 0;
      
      for (final entity in await dataDir.list(recursive: true).toList()) {
        if (entity is File) {
          dataSize += await entity.length();
        }
      }
      
      for (final entity in await backupDir.list(recursive: true).toList()) {
        if (entity is File) {
          backupSize += await entity.length();
        }
      }
      
      for (final entity in await logsDir.list(recursive: true).toList()) {
        if (entity is File) {
          logsSize += await entity.length();
        }
      }
      
      return StorageStats(
        totalSize: dataSize + backupSize + logsSize,
        dataSize: dataSize,
        backupSize: backupSize,
        logsSize: logsSize,
        backupCount: (await getAvailableBackups()).length,
      );
    } catch (e) {
      Logs().e('[DataPersistence] Failed to get storage stats', e);
      return StorageStats(
        totalSize: 0,
        dataSize: 0,
        backupSize: 0,
        logsSize: 0,
        backupCount: 0,
      );
    }
  }
}

/// Backup information
class BackupInfo {
  final String path;
  final String filename;
  final DateTime timestamp;
  final int size;
  final String? version;

  BackupInfo({
    required this.path,
    required this.filename,
    required this.timestamp,
    required this.size,
    this.version,
  });

  String get formattedSize => _formatBytes(size);
  String get formattedTimestamp => timestamp.toLocal().toString();

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
}

/// Storage statistics
class StorageStats {
  final int totalSize;
  final int dataSize;
  final int backupSize;
  final int logsSize;
  final int backupCount;

  StorageStats({
    required this.totalSize,
    required this.dataSize,
    required this.backupSize,
    required this.logsSize,
    required this.backupCount,
  });

  String get formattedTotalSize => BackupInfo._formatBytes(totalSize);
  String get formattedDataSize => BackupInfo._formatBytes(dataSize);
  String get formattedBackupSize => BackupInfo._formatBytes(backupSize);
  String get formattedLogsSize => BackupInfo._formatBytes(logsSize);
}