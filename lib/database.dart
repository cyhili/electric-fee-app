import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';

import 'dart:io';
import 'dart:math';

late Database _db;

Future<void> initDb() async {
  final docsDir = await getApplicationDocumentsDirectory();
  final dbPath = join(docsDir.path, 'electric_fee.db');
  _db = await openDatabase(dbPath, version: 3, onCreate: _onCreate, onUpgrade: _onUpgrade);
}

Future<void> _onCreate(Database db, int version) async {
  await db.execute('''
    CREATE TABLE records (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      type TEXT NOT NULL,
      amount REAL NOT NULL,
      date TEXT NOT NULL,
      status TEXT NOT NULL,
      note TEXT,
      write_off_sync_id TEXT,
      created_at TEXT NOT NULL,
      sync_id TEXT NOT NULL UNIQUE,
      updated_at TEXT NOT NULL,
      deleted INTEGER NOT NULL DEFAULT 0
    )
  ''');
  await db.execute('''
    CREATE TABLE write_offs (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      income_total REAL NOT NULL,
      payment_total REAL NOT NULL,
      net_total REAL NOT NULL,
      record_count INTEGER NOT NULL,
      created_at TEXT NOT NULL,
      sync_id TEXT NOT NULL UNIQUE,
      updated_at TEXT NOT NULL,
      deleted INTEGER NOT NULL DEFAULT 0
    )
  ''');
  await db.execute('''
    CREATE TABLE device_meta (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    )
  ''');
}

Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
  if (oldVersion < 2) {
    final cols = await db.rawQuery('PRAGMA table_info(records)');
    final names = cols.map((c) => c['name'] as String).toList();
    if (!names.contains('write_off_id')) {
      await db.execute('ALTER TABLE records ADD COLUMN write_off_id INTEGER');
    }
    await db.execute('''
      CREATE TABLE IF NOT EXISTS write_offs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        income_total REAL NOT NULL,
        payment_total REAL NOT NULL,
        net_total REAL NOT NULL,
        record_count INTEGER NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');
  }
  if (oldVersion < 3) {
    final rCols = await db.rawQuery('PRAGMA table_info(records)');
    final rNames = rCols.map((c) => c['name'] as String).toList();
    if (!rNames.contains('sync_id')) {
      await db.execute('ALTER TABLE records ADD COLUMN sync_id TEXT');
      await db.execute('ALTER TABLE records ADD COLUMN updated_at TEXT');
      await db.execute('ALTER TABLE records ADD COLUMN deleted INTEGER NOT NULL DEFAULT 0');
      await db.execute('ALTER TABLE records ADD COLUMN write_off_sync_id TEXT');
      final rows = await db.rawQuery('SELECT id, created_at, write_off_id FROM records');
      for (final r in rows) {
        final sid = _genSyncId();
        final ca = r['created_at'] as String;
        await db.rawUpdate(
          'UPDATE records SET sync_id=?, updated_at=?, write_off_sync_id=(SELECT sync_id FROM write_offs WHERE id=?) WHERE id=?',
          [sid, ca, r['write_off_id'], r['id']]);
      }
    }
    final wCols = await db.rawQuery('PRAGMA table_info(write_offs)');
    final wNames = wCols.map((c) => c['name'] as String).toList();
    if (!wNames.contains('sync_id')) {
      await db.execute('ALTER TABLE write_offs ADD COLUMN sync_id TEXT');
      await db.execute('ALTER TABLE write_offs ADD COLUMN updated_at TEXT');
      await db.execute('ALTER TABLE write_offs ADD COLUMN deleted INTEGER NOT NULL DEFAULT 0');
      final wRows = await db.rawQuery('SELECT id, created_at FROM write_offs');
      for (final w in wRows) {
        final sid = _genSyncId();
        final ca = w['created_at'] as String;
        await db.rawUpdate('UPDATE write_offs SET sync_id=?, updated_at=? WHERE id=?', [sid, ca, w['id']]);
      }
    }
    await db.execute('''
      CREATE TABLE IF NOT EXISTS device_meta (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
  }
}

String _now() => DateTime.now().toIso8601String();
String _genSyncId() {
  final now = DateTime.now().microsecondsSinceEpoch;
  final random = Random().nextInt(0xFFFFFFFF);
  return '${now.toRadixString(16)}-${random.toRadixString(16).padLeft(8, '0')}';
}

Future<String> getDeviceId() async {
  final rows = await _db.rawQuery('SELECT value FROM device_meta WHERE key=?', ['device_id']);
  if (rows.isNotEmpty) return rows.first['value'] as String;
  final id = _genSyncId();
  await _db.insert('device_meta', {'key': 'device_id', 'value': id});
  return id;
}

Future<void> addRecord(String type, double amount, String date, String status, String note) async {
  final now = _now();
  await _db.insert('records', {
    'type': type, 'amount': amount, 'date': date, 'status': status,
    'note': note, 'write_off_sync_id': null, 'created_at': now,
    'sync_id': _genSyncId(), 'updated_at': now, 'deleted': 0,
  });
}

Future<List<Map<String, dynamic>>> getRecords({int? limit, String? typeFilter}) async {
  var query = 'SELECT * FROM records WHERE write_off_sync_id IS NULL AND deleted = 0';
  List<dynamic> args = [];
  if (typeFilter != null) {
    query += ' AND type = ?';
    args.add(typeFilter);
  }
  query += ' ORDER BY date DESC, id DESC';
  if (limit != null) query += ' LIMIT $limit';
  return await _db.rawQuery(query, args);
}

Future<void> updateRecord(int id, String type, double amount, String date, String status, String note) async {
  await _db.update('records', {
    'type': type, 'amount': amount, 'date': date, 'status': status, 'note': note,
    'updated_at': _now(),
  }, where: 'id = ?', whereArgs: [id]);
}

Future<void> deleteRecord(int id) async {
  await _db.update('records', {'deleted': 1, 'updated_at': _now()}, where: 'id = ?', whereArgs: [id]);
}

Future<Map<String, dynamic>?> writeOffAll(String? name) async {
  if (name == null || name.trim().isEmpty) {
    name = DateTime.now().toString().substring(0, 16);
  }
  final pending = await _db.rawQuery('SELECT * FROM records WHERE write_off_sync_id IS NULL AND deleted = 0');
  if (pending.isEmpty) return null;

  double incomeTotal = 0, paymentTotal = 0;
  for (final r in pending) {
    if (r['type'] == '收入') incomeTotal += (r['amount'] as num).toDouble();
    else paymentTotal += (r['amount'] as num).toDouble();
  }
  final netTotal = incomeTotal - paymentTotal;
  final now = _now();
  final woSyncId = _genSyncId();

  final id = await _db.insert('write_offs', {
    'name': name, 'income_total': incomeTotal, 'payment_total': paymentTotal,
    'net_total': netTotal, 'record_count': pending.length, 'created_at': now,
    'sync_id': woSyncId, 'updated_at': now, 'deleted': 0,
  });

  await _db.rawUpdate(
    "UPDATE records SET write_off_sync_id=?, status='已收', updated_at=? WHERE write_off_sync_id IS NULL AND deleted=0 AND type='收入' AND status='待收'",
    [woSyncId, now],
  );
  await _db.rawUpdate(
    "UPDATE records SET write_off_sync_id=?, status='已付', updated_at=? WHERE write_off_sync_id IS NULL AND deleted=0 AND type='支付' AND status='待付'",
    [woSyncId, now],
  );
  await _db.rawUpdate('UPDATE records SET write_off_sync_id=?, updated_at=? WHERE write_off_sync_id IS NULL AND deleted=0', [woSyncId, now]);

  return {
    'id': id, 'name': name, 'income_total': incomeTotal,
    'payment_total': paymentTotal, 'net_total': netTotal,
    'record_count': pending.length,
  };
}

Future<List<Map<String, dynamic>>> getWriteOffs() async {
  return await _db.rawQuery('SELECT * FROM write_offs WHERE deleted = 0 ORDER BY created_at DESC');
}

Future<Map<String, dynamic>?> getWriteOffDetails(int writeOffId) async {
  final wo = await _db.rawQuery('SELECT * FROM write_offs WHERE id=? AND deleted=0', [writeOffId]);
  if (wo.isEmpty) return null;
  final woSyncId = wo.first['sync_id'] as String;
  final records = await _db.rawQuery(
    'SELECT * FROM records WHERE write_off_sync_id=? AND deleted=0 ORDER BY type DESC, id', [woSyncId],
  );
  return {'write_off': wo.first, 'records': records};
}

Future<void> deleteWriteOff(int writeOffId) async {
  final now = _now();
  final wo = await _db.rawQuery('SELECT sync_id FROM write_offs WHERE id=?', [writeOffId]);
  if (wo.isEmpty) return;
  final woSyncId = wo.first['sync_id'] as String;
  await _db.rawUpdate('UPDATE records SET deleted=1, updated_at=? WHERE write_off_sync_id=?', [now, woSyncId]);
  await _db.rawUpdate('UPDATE write_offs SET deleted=1, updated_at=? WHERE id=?', [now, writeOffId]);
}

Future<Map<String, double>> getSummary() async {
  double collected = _sum(await _db.rawQuery(
    "SELECT COALESCE(SUM(amount), 0) as s FROM records WHERE type='收入' AND status='已收' AND write_off_sync_id IS NULL AND deleted=0"));
  double pendingCollect = _sum(await _db.rawQuery(
    "SELECT COALESCE(SUM(amount), 0) as s FROM records WHERE type='收入' AND status='待收' AND write_off_sync_id IS NULL AND deleted=0"));
  double paid = _sum(await _db.rawQuery(
    "SELECT COALESCE(SUM(amount), 0) as s FROM records WHERE type='支付' AND status='已付' AND write_off_sync_id IS NULL AND deleted=0"));
  double pendingPay = _sum(await _db.rawQuery(
    "SELECT COALESCE(SUM(amount), 0) as s FROM records WHERE type='支付' AND status='待付' AND write_off_sync_id IS NULL AND deleted=0"));

  final lastWo = await _db.rawQuery('SELECT net_total FROM write_offs WHERE deleted=0 ORDER BY created_at DESC LIMIT 1');
  double profit;
  if (lastWo.isNotEmpty) {
    profit = (lastWo.first['net_total'] as num).toDouble();
  } else {
    profit = collected - paid;
  }

  return {
    'collected': collected, 'pending_collect': pendingCollect,
    'paid': paid, 'pending_pay': pendingPay, 'profit': profit,
  };
}

double _sum(List<Map<String, dynamic>> rows) => (rows.first['s'] as num).toDouble();

Future<String> getProfitFormula() async {
  final lastWo = await _db.rawQuery('SELECT sync_id FROM write_offs WHERE deleted=0 ORDER BY created_at DESC LIMIT 1');
  List<Map<String, dynamic>> incomes;
  List<Map<String, dynamic>> payments;
  if (lastWo.isNotEmpty) {
    final wSyncId = lastWo.first['sync_id'];
    incomes = await _db.rawQuery(
      "SELECT amount FROM records WHERE type='收入' AND status='已收' AND write_off_sync_id=? AND deleted=0 ORDER BY date DESC, id DESC", [wSyncId]);
    payments = await _db.rawQuery(
      "SELECT amount FROM records WHERE type='支付' AND status='已付' AND write_off_sync_id=? AND deleted=0 ORDER BY date DESC, id DESC", [wSyncId]);
  } else {
    incomes = await _db.rawQuery(
      "SELECT amount FROM records WHERE type='收入' AND status='已收' AND write_off_sync_id IS NULL AND deleted=0 ORDER BY date DESC, id DESC");
    payments = await _db.rawQuery(
      "SELECT amount FROM records WHERE type='支付' AND status='已付' AND write_off_sync_id IS NULL AND deleted=0 ORDER BY date DESC, id DESC");
  }

  double profit = 0;
  final parts = <String>[];
  for (final r in incomes) {
    final amt = (r['amount'] as num).toDouble();
    profit += amt;
    parts.add(amt.toStringAsFixed(2));
  }
  for (final r in payments) {
    final amt = (r['amount'] as num).toDouble();
    profit -= amt;
    parts.add('-${amt.toStringAsFixed(2)}');
  }

  if (parts.isEmpty) return '0.00=0.00';
  String formula = parts[0];
  for (var i = 1; i < parts.length; i++) {
    formula += parts[i].startsWith('-') ? parts[i] : '+${parts[i]}';
  }
  formula += '=${profit.toStringAsFixed(2)}';
  return formula;
}

Future<List<Map<String, dynamic>>> getStats(String period) async {
  String group;
  if (period == 'month') {
    group = "substr(created_at, 1, 7)";
  } else if (period == 'quarter') {
    group = "substr(created_at, 1, 4) || '-Q' || ((CAST(substr(created_at, 6, 2) AS INTEGER) - 1) / 3 + 1)";
  } else {
    group = "substr(created_at, 1, 4)";
  }
  return await _db.rawQuery('''
    SELECT $group as period, COUNT(*) as count,
      SUM(income_total) as income_total, SUM(payment_total) as payment_total, SUM(net_total) as net_total
    FROM write_offs WHERE deleted=0 GROUP BY $group ORDER BY period DESC
  ''');
}

Future<String> exportToExcel() async {
  final dir = await getApplicationDocumentsDirectory();
  final filepath = join(dir.path, '记账_${DateTime.now().millisecondsSinceEpoch}.csv');

  final allRecords = await _db.rawQuery('''
    SELECT r.*, w.name as write_off_name FROM records r
    LEFT JOIN write_offs w ON r.write_off_sync_id = w.sync_id
    WHERE r.deleted=0
    ORDER BY r.date DESC, r.id DESC
  ''');
  final writeOffs = await _db.rawQuery('SELECT * FROM write_offs WHERE deleted=0 ORDER BY created_at DESC');
  final summary = await getSummary();

  final buf = StringBuffer();
  buf.write('\uFEFF');
  buf.writeln('=== 记账记录 ===');
  buf.writeln('序号,类型,金额(元),日期,状态,核销批次,备注,创建时间');
  for (var i = 0; i < allRecords.length; i++) {
    final r = allRecords[i];
    buf.writeln([
      i + 1, r['type'], (r['amount'] as num).toStringAsFixed(2),
      r['date'], r['status'], r['write_off_name'] ?? '', r['note'] ?? '',
      (r['created_at'] as String).substring(0, 19),
    ].map((v) => '"$v"').join(','));
  }
  buf.writeln();
  buf.writeln('=== 核销批次 ===');
  buf.writeln('序号,核销名称,核销时间,收入总额,支付总额,净额,记录数');
  for (var i = 0; i < writeOffs.length; i++) {
    final w = writeOffs[i];
    buf.writeln([
      i + 1, w['name'], (w['created_at'] as String).substring(0, 19),
      (w['income_total'] as num).toStringAsFixed(2),
      (w['payment_total'] as num).toStringAsFixed(2),
      (w['net_total'] as num).toStringAsFixed(2),
      w['record_count'],
    ].map((v) => '"$v"').join(','));
  }
  buf.writeln();
  buf.writeln('=== 汇总 ===');
  buf.writeln('项目,金额(元)');
  buf.writeln('"当前未核销-收入已收","${summary['collected']!.toStringAsFixed(2)}"');
  buf.writeln('"当前未核销-收入待收","${summary['pending_collect']!.toStringAsFixed(2)}"');
  buf.writeln('"当前未核销-支付已付","${summary['paid']!.toStringAsFixed(2)}"');
  buf.writeln('"当前未核销-支付待付","${summary['pending_pay']!.toStringAsFixed(2)}"');
  buf.writeln('"当前未核销-净收益","${summary['profit']!.toStringAsFixed(2)}"');

  await File(filepath).writeAsString(buf.toString());
  return filepath;
}

Future<Map<String, dynamic>> getAllData() async {
  final deviceId = await getDeviceId();
  final records = await _db.rawQuery(
    'SELECT sync_id, type, amount, date, status, note, write_off_sync_id, created_at, updated_at, deleted FROM records');
  final writeOffs = await _db.rawQuery(
    'SELECT sync_id, name, income_total, payment_total, net_total, record_count, created_at, updated_at, deleted FROM write_offs');
  return {
    'device_id': deviceId,
    'records': records,
    'write_offs': writeOffs,
  };
}

Future<int> mergeData(Map<String, dynamic> data) async {
  int changes = 0;
  final remoteRecords = data['records'] as List;
  final remoteWriteOffs = data['write_offs'] as List;

  for (final r in remoteRecords) {
    final syncId = r['sync_id'] as String;
    final local = await _db.rawQuery('SELECT sync_id, updated_at FROM records WHERE sync_id=?', [syncId]);
    if (local.isEmpty) {
      await _db.insert('records', {
        'type': r['type'], 'amount': (r['amount'] as num).toDouble(), 'date': r['date'],
        'status': r['status'], 'note': r['note'], 'write_off_sync_id': r['write_off_sync_id'],
        'created_at': r['created_at'], 'sync_id': syncId, 'updated_at': r['updated_at'],
        'deleted': r['deleted'] as int,
      });
      changes++;
    } else {
      final localUpdatedAt = local.first['updated_at'] as String;
      final remoteUpdatedAt = r['updated_at'] as String;
      if (remoteUpdatedAt.compareTo(localUpdatedAt) > 0) {
        await _db.update('records', {
          'type': r['type'], 'amount': (r['amount'] as num).toDouble(), 'date': r['date'],
          'status': r['status'], 'note': r['note'], 'write_off_sync_id': r['write_off_sync_id'],
          'updated_at': remoteUpdatedAt, 'deleted': r['deleted'] as int,
        }, where: 'sync_id = ?', whereArgs: [syncId]);
        changes++;
      }
    }
  }

  for (final w in remoteWriteOffs) {
    final syncId = w['sync_id'] as String;
    final local = await _db.rawQuery('SELECT sync_id, updated_at FROM write_offs WHERE sync_id=?', [syncId]);
    if (local.isEmpty) {
      await _db.insert('write_offs', {
        'name': w['name'], 'income_total': (w['income_total'] as num).toDouble(),
        'payment_total': (w['payment_total'] as num).toDouble(),
        'net_total': (w['net_total'] as num).toDouble(),
        'record_count': w['record_count'] as int, 'created_at': w['created_at'],
        'sync_id': syncId, 'updated_at': w['updated_at'], 'deleted': w['deleted'] as int,
      });
      changes++;
    } else {
      final localUpdatedAt = local.first['updated_at'] as String;
      final remoteUpdatedAt = w['updated_at'] as String;
      if (remoteUpdatedAt.compareTo(localUpdatedAt) > 0) {
        await _db.update('write_offs', {
          'name': w['name'], 'income_total': (w['income_total'] as num).toDouble(),
          'payment_total': (w['payment_total'] as num).toDouble(),
          'net_total': (w['net_total'] as num).toDouble(),
          'record_count': w['record_count'] as int, 'updated_at': remoteUpdatedAt,
          'deleted': w['deleted'] as int,
        }, where: 'sync_id = ?', whereArgs: [syncId]);
        changes++;
      }
    }
  }

  return changes;
}