import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'database.dart' as db;
import 'sync.dart' as sync;

const themeColor = Color(0xFF1976D2);

String fmtMoney(num v) => '¥${v.toStringAsFixed(2)}';
String fmtDt(String s) => s.length >= 19 ? s.substring(0, 19).replaceFirst('T', ' ') : s;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await db.initDb();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '记账',
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: themeColor), useMaterial3: true),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _currentIndex = 0;
  final _homeKey = GlobalKey<_HomeContentState>();
  final _recordsKey = GlobalKey<_RecordsContentState>();
  final _statsKey = GlobalKey<_StatsContentState>();

  void _refreshAll() {
    _homeKey.currentState?.reload();
    _recordsKey.currentState?.reload();
    _statsKey.currentState?.reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(index: _currentIndex, children: [
        HomeContent(key: _homeKey, onRefresh: _refreshAll),
        RecordsContent(key: _recordsKey, onRefresh: _refreshAll),
        StatsContent(key: _statsKey, onRefresh: _refreshAll),
        SettingsContent(onRefresh: _refreshAll),
      ]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (i) => setState(() => _currentIndex = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: '首页'),
          NavigationDestination(icon: Icon(Icons.list_outlined), selectedIcon: Icon(Icons.list), label: '记录'),
          NavigationDestination(icon: Icon(Icons.bar_chart_outlined), selectedIcon: Icon(Icons.bar_chart), label: '统计'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: '设置'),
        ],
      ),
    );
  }
}

class HomeContent extends StatefulWidget {
  final VoidCallback onRefresh;
  const HomeContent({super.key, required this.onRefresh});
  @override
  State<HomeContent> createState() => _HomeContentState();
}

class _HomeContentState extends State<HomeContent> {
  List<Map<String, dynamic>> _items = [];
  Map<String, double> _summary = {};
  String _profitFormula = '';

  @override
  void initState() { super.initState(); reload(); }

  void reload() async {
    final records = await db.getRecords(limit: 10);
    final writeOffs = await db.getWriteOffs();
    final items = <Map<String, dynamic>>[];
    for (final r in records) items.add({'kind': 'record', 'data': r, 'sort': r['created_at']});
    for (final w in writeOffs) items.add({'kind': 'write_off', 'data': w, 'sort': w['created_at']});
    items.sort((a, b) => (b['sort'] as String).compareTo(a['sort'] as String));
    final summary = await db.getSummary();
    final formula = await db.getProfitFormula();
    if (mounted) setState(() { _items = items; _summary = summary; _profitFormula = formula; });
  }

  @override
  Widget build(BuildContext context) {
    final profit = _summary['profit'] ?? 0;
    return SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
      _buildSummaryCard(profit),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: FilledButton.icon(onPressed: () => _showRecordDialog(context, '收入', null, reload), icon: const Icon(Icons.arrow_downward), label: const Text('收入'), style: FilledButton.styleFrom(backgroundColor: Colors.green))),
        const SizedBox(width: 10),
        Expanded(child: FilledButton.icon(onPressed: () => _showRecordDialog(context, '支付', null, reload), icon: const Icon(Icons.arrow_upward), label: const Text('支付'), style: FilledButton.styleFrom(backgroundColor: Colors.red))),
      ]),
      const SizedBox(height: 10),
      FilledButton.icon(onPressed: () => _showWriteOffDialog(context, reload), icon: const Icon(Icons.check_circle), label: const Text('一键核销')),
      const SizedBox(height: 16),
      const Text('最近记录', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      if (_items.isEmpty)
        const Padding(padding: EdgeInsets.all(40), child: Center(child: Text('暂无记录，点击上方按钮新增', style: TextStyle(color: Colors.grey))))
      else
        ..._items.map((item) => item['kind'] == 'record' ? _buildRecordItem(item['data']) : _buildWriteOffItem(item['data'])),
    ]));
  }

  Widget _buildSummaryCard(double profit) {
    final s = _summary;
    return Card(elevation: 3, child: Padding(padding: const EdgeInsets.all(20), child: Column(children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('记账汇总', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)), const Icon(Icons.account_balance_wallet, color: themeColor)]),
      const Divider(),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [_mc('收入已收', s['collected'] ?? 0, Colors.green), _mc('收入待收', s['pending_collect'] ?? 0, Colors.orange)]),
      const SizedBox(height: 8),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [_mc('支付已付', s['paid'] ?? 0, Colors.red), _mc('支付待付', s['pending_pay'] ?? 0, Colors.orange)]),
      const Divider(),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        const Text('净收益', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
        Row(children: [Text(fmtMoney(profit), style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: profit >= 0 ? Colors.green : Colors.red)), IconButton(icon: const Icon(Icons.copy, size: 16), tooltip: '复制收益公式', onPressed: () { Clipboard.setData(ClipboardData(text: _profitFormula)); ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已复制: $_profitFormula'))); })]),
      ]),
    ])));
  }

  Widget _mc(String label, double value, Color color) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)), Text(fmtMoney(value), style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: color))]);

  Widget _buildRecordItem(Map<String, dynamic> r) {
    final isIncome = r['type'] == '收入';
    final isDone = r['status'] == '已收' || r['status'] == '已付';
    return Card(elevation: 1, child: InkWell(onTap: () => _showRecordDialog(context, r['type'], r, reload), child: Padding(padding: const EdgeInsets.all(12), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Row(children: [Container(width: 40, height: 40, decoration: BoxDecoration(color: Colors.blue[50], shape: BoxShape.circle), child: Icon(isIncome ? Icons.arrow_downward : Icons.arrow_upward, color: isIncome ? Colors.green : Colors.red, size: 20)), const SizedBox(width: 12), Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(fmtMoney(r['amount']), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)), Text('${r['type']} · ${r['date']}', style: const TextStyle(fontSize: 12, color: Colors.grey))])]),
      Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), decoration: BoxDecoration(color: isDone ? Colors.green[50] : Colors.orange[50], borderRadius: BorderRadius.circular(10)), child: Text(r['status'], style: TextStyle(fontSize: 11, color: isDone ? Colors.green : Colors.orange))),
    ]))));
  }

  Widget _buildWriteOffItem(Map<String, dynamic> w) {
    final net = (w['net_total'] as num).toDouble();
    return Card(elevation: 1, child: InkWell(onTap: () => _showWriteOffDetailDialog(context, w['id'], reload), child: Padding(padding: const EdgeInsets.all(12), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Row(children: [Container(width: 40, height: 40, decoration: BoxDecoration(color: Colors.blue[50], shape: BoxShape.circle), child: const Icon(Icons.check_circle, color: themeColor, size: 20)), const SizedBox(width: 12), Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(w['name'], style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)), Text('核销${w['record_count']}条 · ${fmtDt(w['created_at'])}', style: const TextStyle(fontSize: 12, color: Colors.grey))])]),
      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [Text(fmtMoney(net), style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: net >= 0 ? Colors.green : Colors.red)), Text('收${fmtMoney(w['income_total']).substring(1)} 付${fmtMoney(w['payment_total']).substring(1)}', style: const TextStyle(fontSize: 10, color: Colors.grey))]),
    ]))));
  }
}

class RecordsContent extends StatefulWidget {
  final VoidCallback onRefresh;
  const RecordsContent({super.key, required this.onRefresh});
  @override
  State<RecordsContent> createState() => _RecordsContentState();
}

class _RecordsContentState extends State<RecordsContent> {
  String? _typeFilter;
  List<Map<String, dynamic>> _items = [];

  @override
  void initState() { super.initState(); reload(); }

  void reload() async {
    final records = await db.getRecords(typeFilter: _typeFilter);
    final writeOffs = _typeFilter == null ? await db.getWriteOffs() : <Map<String, dynamic>>[];
    final items = <Map<String, dynamic>>[];
    for (final r in records) items.add({'kind': 'record', 'data': r, 'sort': r['created_at']});
    for (final w in writeOffs) items.add({'kind': 'write_off', 'data': w, 'sort': w['created_at']});
    items.sort((a, b) => (b['sort'] as String).compareTo(a['sort'] as String));
    if (mounted) setState(() => _items = items);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
      const Text('全部记录', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      Row(children: [
        FilledButton(onPressed: () { setState(() => _typeFilter = null); reload(); }, child: const Text('全部')),
        const SizedBox(width: 8),
        FilledButton(onPressed: () { setState(() => _typeFilter = '收入'); reload(); }, child: const Text('收入')),
        const SizedBox(width: 8),
        FilledButton(onPressed: () { setState(() => _typeFilter = '支付'); reload(); }, child: const Text('支付')),
      ]),
      const SizedBox(height: 8),
      if (_items.isEmpty)
        const Padding(padding: EdgeInsets.all(40), child: Center(child: Text('暂无记录', style: TextStyle(color: Colors.grey))))
      else
        ..._items.map((item) => item['kind'] == 'record' ? _buildRecordItem(item['data']) : _buildWriteOffItem(item['data'])),
    ]));
  }

  Widget _buildRecordItem(Map<String, dynamic> r) {
    final isIncome = r['type'] == '收入';
    final isDone = r['status'] == '已收' || r['status'] == '已付';
    return Card(elevation: 1, child: InkWell(onTap: () => _showRecordDialog(context, r['type'], r, reload), child: Padding(padding: const EdgeInsets.all(12), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Row(children: [Container(width: 40, height: 40, decoration: BoxDecoration(color: Colors.blue[50], shape: BoxShape.circle), child: Icon(isIncome ? Icons.arrow_downward : Icons.arrow_upward, color: isIncome ? Colors.green : Colors.red, size: 20)), const SizedBox(width: 12), Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(fmtMoney(r['amount']), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)), Text('${r['type']} · ${r['date']}', style: const TextStyle(fontSize: 12, color: Colors.grey))])]),
      Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), decoration: BoxDecoration(color: isDone ? Colors.green[50] : Colors.orange[50], borderRadius: BorderRadius.circular(10)), child: Text(r['status'], style: TextStyle(fontSize: 11, color: isDone ? Colors.green : Colors.orange))),
    ]))));
  }

  Widget _buildWriteOffItem(Map<String, dynamic> w) {
    final net = (w['net_total'] as num).toDouble();
    return Card(elevation: 1, child: InkWell(onTap: () => _showWriteOffDetailDialog(context, w['id'], reload), child: Padding(padding: const EdgeInsets.all(12), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Row(children: [Container(width: 40, height: 40, decoration: BoxDecoration(color: Colors.blue[50], shape: BoxShape.circle), child: const Icon(Icons.check_circle, color: themeColor, size: 20)), const SizedBox(width: 12), Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(w['name'], style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)), Text('核销${w['record_count']}条 · ${fmtDt(w['created_at'])}', style: const TextStyle(fontSize: 12, color: Colors.grey))])]),
      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [Text(fmtMoney(net), style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: net >= 0 ? Colors.green : Colors.red)), Text('收${fmtMoney(w['income_total']).substring(1)} 付${fmtMoney(w['payment_total']).substring(1)}', style: const TextStyle(fontSize: 10, color: Colors.grey))]),
    ]))));
  }
}

class StatsContent extends StatefulWidget {
  final VoidCallback onRefresh;
  const StatsContent({super.key, required this.onRefresh});
  @override
  State<StatsContent> createState() => _StatsContentState();
}

class _StatsContentState extends State<StatsContent> {
  List<Map<String, dynamic>> _stats = [];
  Map<String, double> _summary = {};
  String _profitFormula = '';

  @override
  void initState() { super.initState(); reload(); }

  void reload() async {
    final stats = await db.getStats('month');
    final summary = await db.getSummary();
    final formula = await db.getProfitFormula();
    if (mounted) setState(() { _stats = stats; _summary = summary; _profitFormula = formula; });
  }

  @override
  Widget build(BuildContext context) {
    final profit = _summary['profit'] ?? 0;
    return SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
      const Text('统计报表', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      const SizedBox(height: 12),
      Card(elevation: 3, child: Padding(padding: const EdgeInsets.all(20), child: Column(children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('记账汇总', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)), const Icon(Icons.account_balance_wallet, color: themeColor)]),
        const Divider(),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [_mc('收入已收', _summary['collected'] ?? 0, Colors.green), _mc('收入待收', _summary['pending_collect'] ?? 0, Colors.orange)]),
        const SizedBox(height: 8),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [_mc('支付已付', _summary['paid'] ?? 0, Colors.red), _mc('支付待付', _summary['pending_pay'] ?? 0, Colors.orange)]),
        const Divider(),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          const Text('净收益', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
          Row(children: [Text(fmtMoney(profit), style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: profit >= 0 ? Colors.green : Colors.red)), IconButton(icon: const Icon(Icons.copy, size: 16), tooltip: '复制收益公式', onPressed: () { Clipboard.setData(ClipboardData(text: _profitFormula)); ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已复制: $_profitFormula'))); })]),
        ]),
      ]))),
      const SizedBox(height: 12),
      const Text('按月统计（核销批次）', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      if (_stats.isEmpty)
        const Text('暂无核销记录', style: TextStyle(color: Colors.grey))
      else
        ..._stats.take(12).map((s) {
          final net = (s['net_total'] as num).toDouble();
          return Card(elevation: 1, child: Padding(padding: const EdgeInsets.all(14), child: Column(children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(s['period'], style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)), Text(fmtMoney(net), style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: net >= 0 ? Colors.green : Colors.red))]),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('收入:${fmtMoney(s['income_total'])}', style: const TextStyle(fontSize: 12, color: Colors.green)), Text('支付:${fmtMoney(s['payment_total'])}', style: const TextStyle(fontSize: 12, color: Colors.red)), Text('核销:${s['count']}次', style: const TextStyle(fontSize: 12, color: Colors.grey))]),
          ])));
        }),
    ]));
  }

  Widget _mc(String label, double value, Color color) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)), Text(fmtMoney(value), style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: color))]);
}

class SettingsContent extends StatefulWidget {
  final VoidCallback onRefresh;
  const SettingsContent({super.key, required this.onRefresh});
  @override
  State<SettingsContent> createState() => _SettingsContentState();
}

class _SettingsContentState extends State<SettingsContent> {
  final _syncMgr = sync.SyncManager();
  bool _syncOn = false;

  @override
  void initState() {
    super.initState();
    _syncMgr.onStateChanged = () { if (mounted) setState(() {}); };
  }

  @override
  void dispose() {
    _syncMgr.onStateChanged = null;
    super.dispose();
  }

  void _toggleSync(bool val) async {
    setState(() => _syncOn = val);
    if (val) { await _syncMgr.start(); }
    else { await _syncMgr.stop(); }
    widget.onRefresh();
  }

  @override
  Widget build(BuildContext context) {
    final devices = _syncMgr.devices;
    return SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
      const Text('设置', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      const SizedBox(height: 16),
      Card(elevation: 2, child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [const Icon(Icons.sync, color: themeColor), const SizedBox(width: 8), const Text('局域网同步', style: TextStyle(fontSize: 16)), const Spacer(), Switch(value: _syncOn, onChanged: _toggleSync)]),
        const SizedBox(height: 4),
        if (!_syncOn)
          const Text('开启后自动发现局域网内其他设备并同步数据', style: TextStyle(fontSize: 12, color: Colors.grey))
        else ...[
          Text('状态: ${_syncMgr.status}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
          if (_syncMgr.lastSyncTime != null)
            Text('上次同步: ${_syncMgr.lastSyncTime!.toString().substring(11, 19)} (变更${_syncMgr.lastSyncChanges}条)', style: const TextStyle(fontSize: 12, color: Colors.grey)),
          const SizedBox(height: 8),
          if (devices.isEmpty)
            const Text('正在扫描设备...', style: TextStyle(fontSize: 13, color: Colors.orange))
          else ...[
            Text('已发现 ${devices.length} 台设备:', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
            const SizedBox(height: 4),
            ...devices.map((d) => Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Row(children: [
              const Icon(Icons.phone_android, size: 16, color: Colors.green),
              const SizedBox(width: 8),
              Text(d.deviceName, style: const TextStyle(fontSize: 13)),
              const SizedBox(width: 8),
              Text('${d.ip}:${d.port}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
            ]))),
          ],
        ],
      ]))),
      Card(elevation: 2, child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [const Icon(Icons.download, color: themeColor), const SizedBox(width: 8), const Text('导出CSV报表', style: TextStyle(fontSize: 16))]),
        const SizedBox(height: 4),
        const Text('导出全部记账记录和核销批次到CSV文件', style: TextStyle(fontSize: 12, color: Colors.grey)),
        const SizedBox(height: 8),
        FilledButton.icon(onPressed: () async {
          try {
            final path = await db.exportToExcel();
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已导出到 $path')));
          } catch (e) {
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('导出失败: $e')));
          }
        }, icon: const Icon(Icons.download), label: const Text('导出CSV')),
      ]))),
      Card(elevation: 2, child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [const Icon(Icons.info_outline, color: themeColor), const SizedBox(width: 8), const Text('关于', style: TextStyle(fontSize: 16))]),
        const SizedBox(height: 4),
        const Text('记账 v3.0 (Flutter)', style: TextStyle(fontSize: 13, color: Colors.grey)),
        const Text('作者: cyhili', style: TextStyle(fontSize: 13, color: Colors.grey)),
        const Text('收入支付管理工具', style: TextStyle(fontSize: 13, color: Colors.grey)),
      ]))),
    ]));
  }
}

void _showRecordDialog(BuildContext context, String defaultType, Map<String, dynamic>? record, VoidCallback onSaved) {
  final typeCtrl = TextEditingController(text: record?['type'] ?? defaultType);
  final amountCtrl = TextEditingController(text: record != null ? record['amount'].toString() : '');
  final dateCtrl = TextEditingController(text: record?['date'] ?? DateTime.now().toString().substring(0, 10));
  final statusCtrl = TextEditingController(text: record?['status'] ?? (defaultType == '收入' ? '待收' : '待付'));
  final noteCtrl = TextEditingController(text: record?['note'] ?? '');
  final editingId = record?['id'];

  showDialog(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setState) => AlertDialog(
    title: Text(record != null ? '编辑记录' : '新增记录'),
    content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      SegmentedButton<String>(segments: const [ButtonSegment(value: '收入', label: Text('收入'), icon: Icon(Icons.arrow_downward)), ButtonSegment(value: '支付', label: Text('支付'), icon: Icon(Icons.arrow_upward))], selected: {typeCtrl.text}, onSelectionChanged: (v) => setState(() => typeCtrl.text = v.first)),
      const SizedBox(height: 12),
      TextField(controller: amountCtrl, decoration: const InputDecoration(labelText: '金额(元)'), keyboardType: TextInputType.number, autofocus: true),
      const SizedBox(height: 12),
      TextField(controller: dateCtrl, decoration: const InputDecoration(labelText: '日期', hintText: 'YYYY-MM-DD')),
      const SizedBox(height: 12),
      SegmentedButton<String>(segments: const [ButtonSegment(value: '待收', label: Text('待收')), ButtonSegment(value: '已收', label: Text('已收')), ButtonSegment(value: '待付', label: Text('待付')), ButtonSegment(value: '已付', label: Text('已付'))], selected: {statusCtrl.text}, onSelectionChanged: (v) => setState(() => statusCtrl.text = v.first)),
      const SizedBox(height: 12),
      TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: '备注'), maxLines: 2),
    ])),
    actions: [
      if (record != null) TextButton(onPressed: () async { await db.deleteRecord(editingId); if (ctx.mounted) Navigator.pop(ctx); onSaved(); sync.SyncManager().notifyDataChange(); }, child: const Text('删除', style: TextStyle(color: Colors.red))),
      TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
      FilledButton(onPressed: () async {
        final amount = double.tryParse(amountCtrl.text) ?? 0;
        if (amount <= 0) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('金额必须大于0'))); return; }
        if (editingId != null) { await db.updateRecord(editingId, typeCtrl.text, amount, dateCtrl.text, statusCtrl.text, noteCtrl.text); }
        else { await db.addRecord(typeCtrl.text, amount, dateCtrl.text, statusCtrl.text, noteCtrl.text); }
        if (ctx.mounted) Navigator.pop(ctx);
        onSaved();
        sync.SyncManager().notifyDataChange();
      }, child: const Text('保存')),
    ],
  )));
}

void _showWriteOffDialog(BuildContext context, VoidCallback onDone) {
  final nameCtrl = TextEditingController(text: DateTime.now().toString().substring(0, 16));
  showDialog(context: context, builder: (ctx) => AlertDialog(
    title: const Text('一键核销'),
    content: Column(mainAxisSize: MainAxisSize.min, children: [
      const Text('将当前所有记录打包为一个核销批次。', style: TextStyle(fontSize: 13, color: Colors.grey)),
      const SizedBox(height: 12),
      TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '核销名称'), autofocus: true),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
      FilledButton(onPressed: () async {
        final result = await db.writeOffAll(nameCtrl.text);
        if (ctx.mounted) Navigator.pop(ctx);
        if (result != null) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已核销 ${result['record_count']} 条，净额 ${fmtMoney(result['net_total'] as num)}'))); }
        else { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('没有待核销的记录'))); }
        onDone();
        sync.SyncManager().notifyDataChange();
      }, child: const Text('确认核销')),
    ],
  ));
}

void _showWriteOffDetailDialog(BuildContext context, int writeOffId, VoidCallback onDeleted) async {
  final detail = await db.getWriteOffDetails(writeOffId);
  if (detail == null || !context.mounted) return;
  final w = detail['write_off'] as Map<String, dynamic>;
  final records = detail['records'] as List;
  final net = (w['net_total'] as num).toDouble();

  showDialog(context: context, builder: (ctx) => AlertDialog(
    title: const Text('核销详情'),
    content: SizedBox(width: double.maxFinite, height: 400, child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('核销名称', style: TextStyle(fontSize: 13, color: Colors.grey)), Text(w['name'], style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500))]),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('核销时间', style: TextStyle(fontSize: 13, color: Colors.grey)), Text(fmtDt(w['created_at']))]),
      const Divider(),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('收入总额', style: TextStyle(fontSize: 12, color: Colors.grey)), Text(fmtMoney(w['income_total']), style: const TextStyle(fontSize: 16, color: Colors.green, fontWeight: FontWeight.bold))]),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('支付总额', style: TextStyle(fontSize: 12, color: Colors.grey)), Text(fmtMoney(w['payment_total']), style: const TextStyle(fontSize: 16, color: Colors.red, fontWeight: FontWeight.bold))]),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('净额', style: TextStyle(fontSize: 12, color: Colors.grey)), Text(fmtMoney(net), style: TextStyle(fontSize: 16, color: net >= 0 ? Colors.green : Colors.red, fontWeight: FontWeight.bold))]),
      ]),
      const Divider(),
      Text('明细记录（${w['record_count']}条）', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
      ...records.map((r) => Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Row(children: [
        Icon(r['type'] == '收入' ? Icons.arrow_downward : Icons.arrow_upward, size: 16, color: r['type'] == '收入' ? Colors.green : Colors.red),
        const SizedBox(width: 8),
        Text(fmtMoney(r['amount']), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
        const SizedBox(width: 8),
        Text('${r['type']} ${r['date']} ${r['status']}', style: const TextStyle(fontSize: 11, color: Colors.grey)),
      ]))),
    ]))),
    actions: [
      TextButton(onPressed: () async {
        final confirmed = await showDialog<bool>(context: ctx, builder: (c2) => AlertDialog(
          title: const Text('确认删除'),
          content: Text('将删除核销批次「${w['name']}」及其全部${w['record_count']}条记录，此操作不可撤销。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c2, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(c2, true), style: FilledButton.styleFrom(backgroundColor: Colors.red), child: const Text('删除')),
          ],
        ));
        if (confirmed == true && ctx.mounted) {
          await db.deleteWriteOff(writeOffId);
          if (ctx.mounted) Navigator.pop(ctx);
          onDeleted();
          sync.SyncManager().notifyDataChange();
        }
      }, child: const Text('删除批次', style: TextStyle(color: Colors.red))),
      TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
    ],
  ));
}
