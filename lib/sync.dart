import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'database.dart' as db;

const int syncPort = 8888;
const Duration scanInterval = Duration(seconds: 10);
const Duration connectTimeout = Duration(milliseconds: 600);

class DiscoveredDevice {
  final String ip;
  final int port;
  String deviceId;
  String deviceName;
  DateTime lastSeen;
  DiscoveredDevice({required this.ip, required this.port, required this.deviceId, required this.deviceName, required this.lastSeen});
}

class SyncManager {
  static final SyncManager _instance = SyncManager._internal();
  factory SyncManager() => _instance;
  SyncManager._internal();

  HttpServer? _server;
  Timer? _scanTimer;
  bool _running = false;
  String _localIp = '';
  String _deviceId = '';
  String _deviceName = 'Flutter设备';
  final Map<String, DiscoveredDevice> _devices = {};

  bool get isRunning => _running;
  String get localIp => _localIp;
  String get deviceId => _deviceId;
  String get deviceName => _deviceName;
  List<DiscoveredDevice> get devices => _devices.values.toList()
    ..sort((a, b) => b.lastSeen.compareTo(a.lastSeen));

  String _status = '未启动';
  String get status => _status;
  int _lastSyncChanges = 0;
  int get lastSyncChanges => _lastSyncChanges;
  DateTime? _lastSyncTime;
  DateTime? get lastSyncTime => _lastSyncTime;

  Function? onStateChanged;
  void _notify() => onStateChanged?.call();
  void _setStatus(String s) { _status = s; _notify(); }

  Future<void> start() async {
    if (_running) return;
    _running = true;
    _deviceId = await db.getDeviceId();
    _localIp = await _getLocalIp();
    _setStatus('正在启动服务器...');
    await _startServer();
    _setStatus('正在扫描设备...');
    _scanTimer?.cancel();
    _scanTimer = Timer.periodic(scanInterval, (_) => _scanAndSync());
    _scanAndSync();
    _setStatus(_localIp.isEmpty ? '已启动 (无WiFi)' : '已启动 $_localIp:$syncPort');
  }

  Future<void> stop() async {
    _running = false;
    _scanTimer?.cancel();
    _scanTimer = null;
    await _server?.close();
    _server = null;
    _devices.clear();
    _setStatus('已停止');
  }

  Future<String> _getLocalIp() async {
    try {
      final interfaces = await NetworkInterface.list();
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (addr.type == InternetAddressType.IPv4 && !addr.isLoopback) {
            return addr.address;
          }
        }
      }
    } catch (_) {}
    return '';
  }

  Future<void> _startServer() async {
    for (int port = syncPort; port < syncPort + 10; port++) {
      try {
        _server = await HttpServer.bind('0.0.0.0', port);
        _server!.listen(_handleRequest);
        return;
      } catch (_) {}
    }
  }

  int get _serverPort => _server?.port ?? syncPort;

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      final path = request.uri.path;
      final method = request.method;

      if (path == '/' || path == '/web') {
        request.response.headers.contentType = ContentType.html;
        request.response.write(_webPage);
      } else if (path == '/info') {
        final info = jsonEncode({'device_id': _deviceId, 'device_name': _deviceName, 'port': _serverPort});
        request.response.headers.contentType = ContentType.json;
        request.response.write(info);
      } else if (path == '/data') {
        final data = await db.getAllData();
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(data));
      } else if (path == '/push' && method == 'POST') {
        final body = await utf8.decoder.bind(request).join();
        final data = jsonDecode(body) as Map<String, dynamic>;
        final changes = await db.mergeData(data);
        if (changes > 0) _notify();
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({'merged': changes}));
      } else if (path == '/api/summary' && method == 'GET') {
        final s = await db.getSummary();
        final formula = await db.getProfitFormula();
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({
          'collected': s['collected'], 'pending_collect': s['pending_collect'],
          'paid': s['paid'], 'pending_pay': s['pending_pay'], 'profit': s['profit'],
          'formula': formula,
        }));
      } else if (path == '/api/records' && method == 'GET') {
        final records = await db.getRecords(limit: 50);
        final list = records.map((r) => {
          'id': r['id'], 'type': r['type'], 'amount': r['amount'],
          'date': r['date'], 'status': r['status'], 'note': r['note'],
        }).toList();
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(list));
      } else if (path == '/api/add' && method == 'POST') {
        final body = await utf8.decoder.bind(request).join();
        final data = jsonDecode(body) as Map<String, dynamic>;
        await db.addRecord(
          data['type'] as String,
          (data['amount'] as num).toDouble(),
          data['date'] as String,
          data['status'] as String,
          data['note'] as String? ?? '',
        );
        await notifyDataChange();
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({'ok': true}));
      } else if (path == '/api/writeoff' && method == 'POST') {
        final body = await utf8.decoder.bind(request).join();
        String? name;
        if (body.isNotEmpty) {
          final data = jsonDecode(body) as Map<String, dynamic>;
          name = data['name'] as String?;
        }
        final result = await db.writeOffAll(name);
        await notifyDataChange();
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(result ?? {'ok': false, 'msg': '没有待核销记录'}));
      } else if (path == '/api/record' && method == 'DELETE') {
        final id = int.tryParse(request.uri.queryParameters['id'] ?? '');
        if (id != null) {
          await db.deleteRecord(id);
          await notifyDataChange();
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({'ok': true}));
        } else {
          request.response.statusCode = HttpStatus.badRequest;
        }
      } else if (path == '/api/writeoffs' && method == 'GET') {
        final wos = await db.getWriteOffs();
        final list = wos.map((w) => {
          'id': w['id'], 'name': w['name'], 'income_total': w['income_total'],
          'payment_total': w['payment_total'], 'net_total': w['net_total'],
          'record_count': w['record_count'], 'created_at': w['created_at'],
        }).toList();
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(list));
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
    } catch (e) {
      request.response.statusCode = HttpStatus.internalServerError;
      request.response.write('Error: $e');
    }
    await request.response.close();
  }

  static const String _webPage = r'''<!DOCTYPE html>
<html lang="zh">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>电费记账管理</title>
<style>
*{margin:0;padding:0;box-sizing:border-box}
body{font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;background:#f5f5f5;color:#333}
.header{background:linear-gradient(135deg,#1a73e8,#4285f4);color:#fff;padding:16px 20px;position:sticky;top:0;z-index:10;box-shadow:0 2px 8px rgba(0,0,0,.15)}
.header h1{font-size:20px;font-weight:600}
.header .dev{font-size:12px;opacity:.8;margin-top:4px}
.container{max-width:600px;margin:0 auto;padding:16px}
.card{background:#fff;border-radius:12px;padding:16px;margin-bottom:16px;box-shadow:0 1px 4px rgba(0,0,0,.08)}
.card h2{font-size:15px;color:#666;margin-bottom:12px;font-weight:500}
.summary-grid{display:grid;grid-template-columns:1fr 1fr;gap:12px}
.summary-item{display:flex;flex-direction:column;align-items:center}
.summary-item .label{font-size:12px;color:#999;margin-bottom:4px}
.summary-item .value{font-size:18px;font-weight:600}
.summary-item.profit{grid-column:1/-1;margin-top:8px;padding-top:12px;border-top:1px solid #eee}
.summary-item.profit .value{font-size:28px;color:#1a73e8}
.form-row{display:flex;gap:12px;margin-bottom:12px;align-items:center}
.form-row label{font-size:13px;color:#666;width:60px;flex-shrink:0}
.form-row input,.form-row select{flex:1;padding:8px 12px;border:1px solid #ddd;border-radius:8px;font-size:14px;outline:none}
.form-row input:focus,.form-row select:focus{border-color:#1a73e8}
.radio-group{display:flex;gap:8px;flex:1}
.radio-group label{width:auto;cursor:pointer;padding:6px 16px;border:1px solid #ddd;border-radius:8px;font-size:13px;text-align:center;transition:all .2s}
.radio-group input{display:none}
.radio-group input:checked+span{color:#1a73e8;font-weight:600}
.radio-group label:has(input:checked){border-color:#1a73e8;background:#e8f0fe}
.btn{width:100%;padding:12px;border:none;border-radius:8px;font-size:15px;font-weight:600;cursor:pointer;transition:all .2s}
.btn-primary{background:#1a73e8;color:#fff}
.btn-primary:hover{background:#1557b0}
.btn-warn{background:#fff3e0;color:#e65100;border:1px solid #ffb74d}
.btn-warn:hover{background:#ffe0b2}
.btn:disabled{opacity:.5;cursor:not-allowed}
table{width:100%;border-collapse:collapse;font-size:13px}
th{text-align:left;padding:8px 4px;color:#999;font-weight:500;border-bottom:2px solid #eee}
td{padding:8px 4px;border-bottom:1px solid #f0f0f0}
td.amount{font-weight:600;text-align:right}
td.amount.income{color:#1a73e8}
td.amount.payment{color:#e65100}
.empty{text-align:center;color:#999;padding:24px}
.formula{font-size:12px;color:#999;margin-top:8px;text-align:center}
.del-btn{color:#f44336;cursor:pointer;font-size:12px}
.del-btn:hover{text-decoration:underline}
.toast{position:fixed;bottom:20px;left:50%;transform:translateX(-50%);background:#333;color:#fff;padding:10px 20px;border-radius:8px;font-size:14px;opacity:0;transition:opacity .3s;z-index:100}
.toast.show{opacity:1}
</style>
</head>
<body>
<div class="header">
  <h1>⚡ 电费记账管理</h1>
  <div class="dev" id="devInfo">加载中...</div>
</div>
<div class="container">
  <div class="card">
    <h2>记账汇总</h2>
    <div class="summary-grid" id="summary">
      <div class="summary-item"><span class="label">收入已收</span><span class="value" id="collected">¥0.00</span></div>
      <div class="summary-item"><span class="label">收入待收</span><span class="value" id="pendingCollect">¥0.00</span></div>
      <div class="summary-item"><span class="label">支付已付</span><span class="value" id="paid">¥0.00</span></div>
      <div class="summary-item"><span class="label">支付待付</span><span class="value" id="pendingPay">¥0.00</span></div>
      <div class="summary-item profit"><span class="label">净收益</span><span class="value" id="profit">¥0.00</span></div>
    </div>
    <div class="formula" id="formula"></div>
  </div>

  <div class="card">
    <h2>新增记录</h2>
    <div class="form-row">
      <label>类型</label>
      <div class="radio-group">
        <label><input type="radio" name="type" value="收入" checked><span>收入</span></label>
        <label><input type="radio" name="type" value="支付"><span>支付</span></label>
      </div>
    </div>
    <div class="form-row">
      <label>金额</label>
      <input type="number" id="amount" step="0.01" placeholder="0.00">
    </div>
    <div class="form-row">
      <label>日期</label>
      <input type="date" id="date">
    </div>
    <div class="form-row">
      <label>状态</label>
      <div class="radio-group">
        <label><input type="radio" name="status" value="已收" checked><span>已收</span></label>
        <label><input type="radio" name="status" value="待收"><span>待收</span></label>
        <label><input type="radio" name="status" value="已付"><span>已付</span></label>
        <label><input type="radio" name="status" value="待付"><span>待付</span></label>
      </div>
    </div>
    <div class="form-row">
      <label>备注</label>
      <input type="text" id="note" placeholder="可选">
    </div>
    <button class="btn btn-primary" id="addBtn" onclick="addRecord()">添加记录</button>
  </div>

  <div class="card">
    <h2>最近记录</h2>
    <div id="records"></div>
  </div>

  <div class="card">
    <button class="btn btn-warn" id="woBtn" onclick="doWriteOff()">一键核销</button>
  </div>
</div>
<div class="toast" id="toast"></div>
<script>
function fmt(v){return '¥'+Number(v||0).toFixed(2)}
function toast(msg){var t=document.getElementById('toast');t.textContent=msg;t.classList.add('show');setTimeout(()=>t.classList.remove('show'),2000)}
function today(){var d=new Date();return d.getFullYear()+'-'+String(d.getMonth()+1).padStart(2,'0')+'-'+String(d.getDate()).padStart(2,'0')}
document.getElementById('date').value=today();

async function loadSummary(){
  try{
    var r=await fetch('/api/summary');var d=await r.json();
    document.getElementById('collected').textContent=fmt(d.collected);
    document.getElementById('pendingCollect').textContent=fmt(d.pending_collect);
    document.getElementById('paid').textContent=fmt(d.paid);
    document.getElementById('pendingPay').textContent=fmt(d.pending_pay);
    document.getElementById('profit').textContent=fmt(d.profit);
    document.getElementById('formula').textContent=d.formula||'';
  }catch(e){console.error(e)}
}

async function loadRecords(){
  try{
    var r=await fetch('/api/records');var list=await r.json();
    var el=document.getElementById('records');
    if(!list.length){el.innerHTML='<div class="empty">暂无记录</div>';return}
    var html='<table><tr><th>类型</th><th>金额</th><th>日期</th><th>状态</th><th>备注</th><th></th></tr>';
    for(var i=0;i<list.length;i++){
      var r=list[i];
      var cls=r.type==='收入'?'income':'payment';
      html+='<tr><td>'+r.type+'</td><td class="amount '+cls+'">'+fmt(r.amount)+'</td><td>'+r.date+'</td><td>'+r.status+'</td><td>'+(r.note||'')+'</td><td><span class="del-btn" onclick="delRecord('+r.id+')">删除</span></td></tr>';
    }
    html+='</table>';el.innerHTML=html;
  }catch(e){console.error(e)}
}

async function addRecord(){
  var type=document.querySelector('input[name=type]:checked').value;
  var amount=parseFloat(document.getElementById('amount').value);
  var date=document.getElementById('date').value;
  var status=document.querySelector('input[name=status]:checked').value;
  var note=document.getElementById('note').value;
  if(!amount||amount<=0){toast('请输入有效金额');return}
  if(type==='收入'&&status==='已付'){status='已收'}
  if(type==='收入'&&status==='待付'){status='待收'}
  if(type==='支付'&&status==='已收'){status='已付'}
  if(type==='支付'&&status==='待收'){status='待付'}
  var btn=document.getElementById('addBtn');btn.disabled=true;
  try{
    var r=await fetch('/api/add',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({type:type,amount:amount,date:date,status:status,note:note})});
    var d=await r.json();
    if(d.ok){toast('添加成功');document.getElementById('amount').value='';document.getElementById('note').value='';loadSummary();loadRecords()}
    else{toast('添加失败')}
  }catch(e){toast('网络错误')}finally{btn.disabled=false}
}

async function delRecord(id){
  if(!confirm('确认删除此记录？'))return;
  try{
    var r=await fetch('/api/record?id='+id,{method:'DELETE'});
    var d=await r.json();
    if(d.ok){toast('已删除');loadSummary();loadRecords()}
  }catch(e){toast('删除失败')}
}

async function doWriteOff(){
  if(!confirm('确认核销所有待核销记录？'))return;
  var btn=document.getElementById('woBtn');btn.disabled=true;
  try{
    var r=await fetch('/api/writeoff',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({name:null})});
    var d=await r.json();
    if(d.ok===false){toast(d.msg||'没有待核销记录')}
    else{toast('核销成功: 收'+fmt(d.income_total)+' 付'+fmt(d.payment_total)+' 净'+fmt(d.net_total));loadSummary();loadRecords()}
  }catch(e){toast('核销失败')}finally{btn.disabled=false}
}

async function loadDevInfo(){
  try{
    var r=await fetch('/info');var d=await r.json();
    document.getElementById('devInfo').textContent='设备: '+d.device_name+' | 端口: '+d.port;
  }catch(e){}
}

loadDevInfo();loadSummary();loadRecords();
</script>
</body>
</html>''';

  Future<void> _scanAndSync() async {
    if (!_running || _localIp.isEmpty) return;
    final parts = _localIp.split('.');
    if (parts.length != 4) return;
    final base = '${parts[0]}.${parts[1]}.${parts[2]}';

    final futures = <Future>[];
    for (int i = 1; i < 255; i++) {
      final ip = '$base.$i';
      if (ip == _localIp) continue;
      futures.add(_probeDevice(ip, syncPort));
    }
    await Future.wait(futures);
    _notify();
  }

  Future<void> _probeDevice(String ip, int port) async {
    try {
      final client = HttpClient();
      client.connectionTimeout = connectTimeout;
      final request = await client.getUrl(Uri.parse('http://$ip:$port/info'));
      final response = await request.close();
      final body = await utf8.decoder.bind(response).join();
      client.close();
      if (response.statusCode == 200) {
        final info = jsonDecode(body) as Map<String, dynamic>;
        final remoteId = info['device_id'] as String;
        if (remoteId == _deviceId) return;
        _devices[remoteId] = DiscoveredDevice(
          ip: ip, port: port,
          deviceId: remoteId,
          deviceName: info['device_name'] as String,
          lastSeen: DateTime.now(),
        );
        await _syncWith(ip, port);
      }
    } catch (_) {}
  }

  Future<void> _syncWith(String ip, int port) async {
    try {
      final client = HttpClient();
      client.connectionTimeout = connectTimeout;

      final pullReq = await client.getUrl(Uri.parse('http://$ip:$port/data'));
      final pullRes = await pullReq.close();
      final pullBody = await utf8.decoder.bind(pullRes).join();
      client.close();

      if (pullRes.statusCode != 200) return;
      final remoteData = jsonDecode(pullBody) as Map<String, dynamic>;
      final changes = await db.mergeData(remoteData);

      final localData = await db.getAllData();
      final pushClient = HttpClient();
      pushClient.connectionTimeout = connectTimeout;
      final pushReq = await pushClient.postUrl(Uri.parse('http://$ip:$port/push'));
      pushReq.headers.contentType = ContentType.json;
      pushReq.write(jsonEncode(localData));
      final pushRes = await pushReq.close();
      await pushRes.drain();
      pushClient.close();

      if (changes > 0) {
        _lastSyncChanges = changes;
        _lastSyncTime = DateTime.now();
        _notify();
      }
    } catch (_) {}
  }

  Future<void> notifyDataChange() async {
    if (!_running || _devices.isEmpty) return;
    final localData = await db.getAllData();
    final futures = <Future>[];
    for (final device in _devices.values) {
      futures.add(_pushTo(device.ip, device.port, localData));
    }
    await Future.wait(futures);
  }

  Future<void> _pushTo(String ip, int port, Map<String, dynamic> data) async {
    try {
      final client = HttpClient();
      client.connectionTimeout = connectTimeout;
      final request = await client.postUrl(Uri.parse('http://$ip:$port/push'));
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(data));
      final response = await request.close();
      await response.drain();
      client.close();
    } catch (_) {}
  }
}