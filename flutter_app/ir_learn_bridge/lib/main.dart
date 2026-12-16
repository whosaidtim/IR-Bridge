import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_libserialport/flutter_libserialport.dart';
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/legacy.dart';

// ---------------- Model ----------------
class IrSignal {
  bool decoded = false;
  String proto = '';
  int addr = 0, cmd = 0;
  bool repeat = false;
  List<int> timings = [];
  int freq = 38000;
  double duty = 0.33;
  IrSignal.fromLine(String line) {
    final m = RegExp(r'proto=(\S+) addr=0x([0-9A-Fa-f]+) cmd=0x([0-9A-Fa-f]+)').firstMatch(line);
    if (m != null) {
      decoded = true;
      proto = m.group(1)!;
      addr = int.parse(m.group(2)!, radix: 16);
      cmd = int.parse(m.group(3)!, radix: 16);
    } else {
      final f = RegExp(r'freq=(\d+)').firstMatch(line);
      if (f != null) freq = int.parse(f.group(1)!);
      final du = RegExp(r'duty=([\d.]+)').firstMatch(line);
      if (du != null) duty = double.parse(du.group(1)!);
      final t = RegExp(r'timings=([\d,]+)').firstMatch(line);
      if (t != null) timings = t.group(1)!.split(',').where((e) => e.isNotEmpty).map(int.parse).toList();
    }
    repeat = line.contains('repeat=1');
  }
  String suggestName() => decoded
      ? '$proto ${addr.toRadixString(16).padLeft(4, '0').toUpperCase()}/${cmd.toRadixString(16).padLeft(4, '0').toUpperCase()}'
      : 'Rohsignal';
  String sendLine() => decoded
      ? 'SEND $proto ${addr.toRadixString(16).toUpperCase()} ${cmd.toRadixString(16).toUpperCase()}'
      : 'SENDRAW freq=$freq duty=${(duty * 100).round()} ${timings.join(',')}';
  static String _bytesLE(int v) =>
      [for (var i = 0; i < 4; i++) ((v >> (8 * i)) & 0xFF).toRadixString(16).padLeft(2, '0').toUpperCase()].join(' ');
  String toIrBlock(String name) => decoded
      ? 'name: $name\ntype: parsed\nprotocol: $proto\naddress: ${_bytesLE(addr)}\ncommand: ${_bytesLE(cmd)}\n'
      : 'name: $name\ntype: raw\nfrequency: $freq\nduty_cycle: ${duty.toStringAsFixed(2)}\ndata: ${timings.join(' ')}\n';
  Map<String, dynamic> toJson() => {
        'decoded': decoded, 'proto': proto, 'addr': addr, 'cmd': cmd,
        'repeat': repeat, 'timings': timings, 'freq': freq, 'duty': duty,
      };
  factory IrSignal.fromJson(Map<String, dynamic> j) {
    final s = IrSignal.fromLine('');
    s.decoded = j['decoded'] ?? false;
    s.proto = j['proto'] ?? '';
    s.addr = j['addr'] ?? 0;
    s.cmd = j['cmd'] ?? 0;
    s.repeat = j['repeat'] ?? false;
    s.timings = List<int>.from(j['timings'] ?? []);
    s.freq = j['freq'] ?? 38000;
    s.duty = (j['duty'] ?? 0.33).toDouble();
    return s;
  }
  String get addrText => decoded ? addr.toRadixString(16).padLeft(4, '0').toUpperCase() : '—';
  String get cmdText => decoded ? cmd.toRadixString(16).padLeft(4, '0').toUpperCase() : '${timings.length} Timings';
}

class Project {
  Map<String, Map<String, IrSignal>> remotes = {};
  String path = '';
  Future<void> load() async {
    final dir = await getApplicationSupportDirectory();
    path = '${dir.path}${Platform.pathSeparator}remotes.json';
    final f = File(path);
    if (await f.exists()) {
      try {
        final data = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        (data['remotes'] as Map<String, dynamic>).forEach((r, sigs) {
          remotes[r] = {};
          (sigs as Map<String, dynamic>).forEach((n, d) {
            remotes[r]![n] = IrSignal.fromJson(d as Map<String, dynamic>);
          });
        });
      } catch (_) {}
    }
  }
  Future<void> save() async {
    final data = {
      'remotes': {
        for (final e in remotes.entries)
          e.key: {for (final s in e.value.entries) s.key: s.value.toJson()}
      }
    };
    await File(path).writeAsString(const JsonEncoder.withIndent(' ').convert(data));
  }
  static Map<String, IrSignal> parseIrFile(String content) {
    int leBytes(String t) {
      var v = 0;
      final parts = t.trim().split(RegExp(r'\s+'));
      for (var i = 0; i < parts.length; i++) {
        v |= (int.tryParse(parts[i], radix: 16) ?? 0) << (8 * i);
      }
      return v;
    }
    final result = <String, IrSignal>{};
    Map<String, String> block = {};
    void flush() {
      if (!block.containsKey('name')) return;
      final sig = IrSignal.fromLine('');
      final name = block['name']!;
      if ((block['type'] ?? 'parsed') == 'raw') {
        sig.decoded = false;
        sig.freq = int.tryParse(block['frequency'] ?? '') ?? 38000;
        sig.duty = double.tryParse(block['duty_cycle'] ?? '') ?? 0.33;
        sig.timings = (block['data'] ?? '').split(RegExp(r'\s+')).where((e) => e.isNotEmpty).map(int.tryParse).whereType<int>().toList();
      } else {
        sig.decoded = true;
        sig.proto = block['protocol'] ?? '';
        sig.addr = leBytes(block['address'] ?? '0');
        sig.cmd = leBytes(block['command'] ?? '0');
      }
      result[name] = sig;
      block = {};
    }
    for (final line in content.split('\n')) {
      final t = line.trim();
      if (t.isEmpty || t.startsWith('#')) continue;
      final idx = t.indexOf(':');
      if (idx < 0) continue;
      final k = t.substring(0, idx), v = t.substring(idx + 1).trim();
      if (k == 'name' && block.isNotEmpty) flush();
      block[k] = v;
    }
    flush();
    return result;
  }

  Future<void> exportIr(String remote, String out) async {
    final b = StringBuffer('Filetype: IR signals file\nVersion: 1\n# \n');
    for (final e in remotes[remote]?.entries ?? <String, IrSignal>{}.entries) {
      b.write('${e.value.toIrBlock(e.key)}# \n');
    }
    await File(out).writeAsString(b.toString());
  }
}

// ---------------- Serial service ----------------
// Bewusst OHNE SerialPortReader-Isolate: Der Reader-Isolate-Thread hängt
// beim Beenden im nativen sp_wait und verhindert das Prozessende
// ("antwortet nicht"). Hier wird stattdessen per Timer synchron gelesen.
class SerialService {
  SerialPort? port;
  String? portName;
  bool get connected => port != null;
  void Function(String line)? onLine;
  void Function()? onDisconnected;

  String _rxBuf = '';
  Timer? _pollTimer;
  bool _closed = false;

  Future<bool> probe(String name) async {
    // Nur USB-serielle Schnittstellen proben: Öffnen/Schließen der
    // Mainboard-Schnittstellen (ttyS*) kann im nativen Aufruf blockieren.
    if (!name.contains('ACM') && !name.contains('USB') && !name.startsWith('COM')) return false;
    SerialPort? p;
    try {
      p = SerialPort(name);
      if (!p.openReadWrite()) { p.dispose(); return false; }
      p.config.baudRate = 115200;
      p.config.parity = SerialPortParity.none;
      p.config.stopBits = 1;
      p.write(Uint8List.fromList(utf8.encode('PING\r\n')));
      final buf = StringBuffer();
      final deadline = DateTime.now().add(const Duration(seconds: 2));
      while (DateTime.now().isBefore(deadline)) {
        final avail = p.bytesAvailable;
        if (avail > 0) {
          final data = p.read(avail, timeout: 50);
          await Future.delayed(const Duration(milliseconds: 10));
          buf.write(utf8.decode(data, allowMalformed: true));
          if (buf.toString().contains('IRLEARN1')) {
            port = p; portName = name;
            _rxBuf = '';
            _pollTimer?.cancel();
            _pollTimer = Timer.periodic(const Duration(milliseconds: 50), (_) => _poll());
            return true;
          }
        } else {
          await Future.delayed(const Duration(milliseconds: 30));
        }
      }
      p.close(); p.dispose();
      return false;
    } catch (_) {
      try { p?.close(); } catch (_) {}
      try { p?.dispose(); } catch (_) {}
      return false;
    }
  }

  void _poll() {
    final p = port;
    if (p == null || _closed) return;
    try {
      if (!p.isOpen) { _lost(); return; }
      final avail = p.bytesAvailable;
      if (avail <= 0) return;
      final data = p.read(avail, timeout: 0);
      if (data.isEmpty) return;
      _rxBuf += utf8.decode(data, allowMalformed: true);
      while (_rxBuf.contains('\n')) {
        final i = _rxBuf.indexOf('\n');
        final line = _rxBuf.substring(0, i).trim();
        _rxBuf = _rxBuf.substring(i + 1);
        if (line.isNotEmpty) onLine?.call(line);
      }
    } catch (_) {
      _lost();
    }
  }

  void _lost() {
    _pollTimer?.cancel();
    _pollTimer = null;
    final p = port;
    port = null;
    try { p?.close(); } catch (_) {}
    try { p?.dispose(); } catch (_) {}
    onDisconnected?.call();
  }

  void writeLine(String s) {
    try {
      port?.write(Uint8List.fromList(utf8.encode('$s\r\n')));
    } catch (_) {
      _lost();
    }
  }

  Future<void> close() async {
    _closed = true;
    _pollTimer?.cancel();
    _pollTimer = null;
    // Port bewusst nicht schliessen/disposen: native Aufrufe koennen
    // blockieren. Das Prozessende (exit nach Cleanup) gibt ihn frei.
    port = null;
  }
}

// ---------------- App ----------------
RoundedRectangleBorder rr(double r) => RoundedRectangleBorder(borderRadius: BorderRadius.circular(r));

ThemeData buildTheme(Brightness b) {
  final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF6750A4), brightness: b);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerLowest,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: rr(9), minimumSize: const Size(64, 44)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(shape: rr(9), minimumSize: const Size(64, 44)),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(shape: rr(9))),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(9)),
      filled: true,
    ),
    dialogTheme: DialogThemeData(shape: rr(16)),
    snackBarTheme: SnackBarThemeData(
      shape: rr(9),
      behavior: SnackBarBehavior.floating,
      contentTextStyle: const TextStyle(fontSize: 13),
    ),
    navigationRailTheme: NavigationRailThemeData(
      indicatorShape: rr(9),
      selectedIconTheme: IconThemeData(color: scheme.onPrimaryContainer),
    ),
    chipTheme: ChipThemeData(shape: rr(9)),
    dataTableTheme: DataTableThemeData(
      headingRowColor: WidgetStatePropertyAll(scheme.secondaryContainer.withValues(alpha: 0.5)),
      dataRowColor: WidgetStatePropertyAll(Colors.transparent),
    ),
  );
}

// Watchdog: Herzschlag-Isolate. Bleibt der Hauptkreis >4s stumm (Hang),
// beendet es den Prozess hart — wie ein aeusseres kill -9.
void _watchdogEntry(SendPort p) {
  Timer? t;
  void arm() {
    t?.cancel();
    t = Timer(const Duration(seconds: 4), () => exit(0));
  }
  arm();
  final rp = ReceivePort();
  p.send(rp.sendPort);
  rp.listen((_) => arm());
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();
  final view = WidgetsBinding.instance.platformDispatcher.views.first;
  final screen = view.physicalSize / view.devicePixelRatio;
  final minSize = Size(math.max(screen.width / 2, 1150), math.max(screen.height / 2, 700));
  await windowManager.setMinimumSize(minSize);
  await windowManager.setPreventClose(true);
  await windowManager.setSize(Size(screen.width * 0.85, screen.height * 0.85));
  runApp(const IrBridgeApp());
}

class IrBridgeApp extends StatefulWidget {
  const IrBridgeApp({super.key});
  @override State<IrBridgeApp> createState() => _IrBridgeAppState();
}

class _IrBridgeAppState extends State<IrBridgeApp> {
  ThemeMode themeMode = ThemeMode.dark;
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'IR Bridge',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: themeMode,
      home: HomePage(
        onToggleTheme: () => setState(() =>
            themeMode = themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark),
        isDark: themeMode == ThemeMode.dark,
      ),
    );
  }
}

/// Full-width signal table: header + rows built from Expanded flex columns,
/// so the table always fills the available width (no intrinsic DataTable width).
class FlexSignalTable extends StatelessWidget {
  final List<String> headers;
  final List<List<String>> rows;
  final int selectedIndex;
  final void Function(int index) onSelect;
  final bool readonly;
  const FlexSignalTable({
    super.key,
    required this.headers,
    required this.rows,
    required this.selectedIndex,
    required this.onSelect,
    this.readonly = false,
  });
  static const flexes = [3, 2, 2, 2, 2];
  Widget _row(BuildContext context, int? index, List<String> cells, bool header) {
    final scheme = Theme.of(context).colorScheme;
    final bg = header
        ? scheme.secondaryContainer.withValues(alpha: 0.55)
        : (!readonly && index != null && index == selectedIndex ? scheme.secondaryContainer.withValues(alpha: 0.65) : Colors.transparent);
    final style = header
        ? Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.bold)
        : Theme.of(context).textTheme.bodyMedium;
    final content = Container(
      decoration: BoxDecoration(color: bg),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
      child: Row(children: [
        for (var i = 0; i < cells.length; i++)
          Expanded(
            flex: i < flexes.length ? flexes[i] : 2,
            child: header
                ? Text(cells[i], style: style, overflow: TextOverflow.ellipsis)
                : Row(children: [
                    if (i == 0 && index != null && !readonly)
                      Icon(index == selectedIndex ? Icons.check_box : Icons.check_box_outline_blank, size: 18),
                    if (i == 0 && index != null && !readonly) const SizedBox(width: 6),
                    Flexible(child: Text(cells[i], style: style, overflow: TextOverflow.ellipsis)),
                  ]),
          ),
      ]),
    );
    if (header || readonly) return content;
    return InkWell(onTap: index == null ? null : () => onSelect(index), child: content);
  }
  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _row(context, null, headers, true),
        Divider(height: 1, color: Theme.of(context).colorScheme.outlineVariant),
        Expanded(
          child: ListView.builder(
            itemCount: rows.length,
            itemBuilder: (context, i) => _row(context, i, rows[i], false),
          ),
        ),
      ],
    );
  }
}

class HomePage extends StatefulWidget {
  final VoidCallback onToggleTheme;
  final bool isDark;
  const HomePage({super.key, required this.onToggleTheme, required this.isDark});
  @override State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WindowListener {
  int _index = 0;
  final Project project = Project();
  final SerialService serial = SerialService();
  final List<IrSignal> learned = [];
  final Map<IrSignal, String> named = {};
  final Map<IrSignal, String> assigned = {};
  final List<String> log = [];
  String statusText = 'Suche Flipper per USB …';
  bool statusOk = false;
  bool _connecting = false;
  bool _closed = false;

  final nameCtrl = TextEditingController();
  final remoteCtrl = TextEditingController(text: 'TV');
  IrSignal? selected;
  String? selectedRemote;
  IrSignal? selectedRemoteSignal;
  final FocusNode remotesFocus = FocusNode();
  SendPort? _watchdogPort;
  Timer? _heartbeat;
  final GlobalKey<_RemoteAdminState> adminKey = GlobalKey<_RemoteAdminState>();

  @override
  void onWindowClose() async {
    windowManager.removeListener(this);
    _heartbeat?.cancel();
    try { await serial.close().timeout(const Duration(seconds: 1)); } catch (_) {}
    try { await windowManager.destroy().timeout(const Duration(seconds: 1)); } catch (_) {}
    exit(0);
  }

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    final rp = ReceivePort();
    rp.listen((msg) {
      if (msg is SendPort && _watchdogPort == null) _watchdogPort = msg;
    });
    Isolate.spawn(_watchdogEntry, rp.sendPort);
    _heartbeat = Timer.periodic(const Duration(milliseconds: 500), (_) {
      _watchdogPort?.send('beat');
    });
    serial.onLine = _onLine;
    serial.onDisconnected = () {
      if (_closed || !mounted) return;
      setState(() { statusText = 'Verbindung verloren — suche Flipper per USB …'; statusOk = false; });
      _connectLoop();
    };
    project.load().then((_) { if (mounted) setState(() {}); });
    _connectLoop();
  }

  @override
  void dispose() {
    _closed = true;
    serial.close();
    super.dispose();
  }

  Future<void> _connectLoop() async {
    if (_connecting) return;
    _connecting = true;
    while (!_closed && !serial.connected) {
      List<String> ports = [];
      try { ports = SerialPort.availablePorts.where((x) => x.contains('ACM') || x.contains('USB') || x.startsWith('COM')).toList(); } catch (_) {}
      bool ok = false;
      for (final p in ports) {
        if (await serial.probe(p)) {
          ok = true;
          if (mounted) setState(() { statusText = 'Verbunden: $p (IR Bridge läuft)'; statusOk = true; });
          break;
        }
      }
      if (!ok && mounted) {
        setState(() { statusText = ports.isEmpty ? 'Kein USB-Gerät gefunden — suche weiter …' : 'Kein IRLEARN1 auf ${ports.join(', ')} — läuft die App am Flipper?'; statusOk = false; });
      }
      if (!ok) await Future.delayed(const Duration(seconds: 2));
    }
    _connecting = false;
  }

  IrSignal? _lastSig;
  DateTime _lastAt = DateTime.fromMillisecondsSinceEpoch(0);
  void _onLine(String line) {
    if (!mounted) return;
    setState(() => log.add(line));
    if (line.startsWith('LEARNED')) {
      final sig = IrSignal.fromLine(line);
      final now = DateTime.now();
      final same = _lastSig != null &&
          _lastSig!.decoded == sig.decoded && _lastSig!.proto == sig.proto &&
          _lastSig!.addr == sig.addr && _lastSig!.cmd == sig.cmd &&
          _lastSig!.timings.join(',') == sig.timings.join(',');
      if (same && now.difference(_lastAt).inMilliseconds < 1000) return;
      _lastSig = sig; _lastAt = now;
      setState(() {
        learned.add(sig);
        selected = sig;
        nameCtrl.text = sig.suggestName();
        statusText = 'Signal empfangen — Name eintragen und übernehmen.';
        statusOk = true;
      });
    }
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(msg, maxLines: 2, overflow: TextOverflow.ellipsis),
        duration: const Duration(milliseconds: 1400),
        width: 340,
      ));
  }

  void _newRemote() {
    setState(() {
      learned.clear();
      named.clear();
      assigned.clear();
      selected = null;
      nameCtrl.clear();
      remoteCtrl.clear();
      statusText = 'Neue Fernbedienung — Name beim „Signal übernehmen“ eintragen.';
      statusOk = false;
    });
  }

  void _saveSelected() {
    final s = selected;
    if (s == null) return;
    final r = remoteCtrl.text.trim().isEmpty ? 'TV' : remoteCtrl.text.trim();
    final n = nameCtrl.text.trim().isEmpty ? s.suggestName() : nameCtrl.text.trim();
    project.remotes.putIfAbsent(r, () => {})[n] = s;
    named[s] = n; assigned[s] = r;
    project.save();
    setState(() => statusText = 'Gespeichert: „$n“ → $r');
    _snack('Gespeichert: $n → $r');
  }

  void _moveSelected(int dir) {
    final s = selected;
    if (s == null) return;
    final idx = learned.indexOf(s);
    final j = idx + dir;
    if (idx < 0 || j < 0 || j >= learned.length) return;
    setState(() {
      learned.removeAt(idx);
      learned.insert(j, s);
      final r = assigned[s];
      final n = named[s];
      final map = r != null ? project.remotes[r] : null;
      if (map != null && n != null && map.containsKey(n)) {
        final entries = map.entries.toList();
        final mi = entries.indexWhere((e) => e.key == n);
        final mj = mi + dir;
        if (mi >= 0 && mj >= 0 && mj < entries.length) {
          final tmp = entries[mi]; entries[mi] = entries[mj]; entries[mj] = tmp;
          project.remotes[r!] = Map.fromEntries(entries);
          project.save();
        }
      }
    });
  }

  void _sendSignal(IrSignal? s) {
    if (s == null) return;
    if (!serial.connected) { setState(() => statusText = 'Nicht verbunden — Flipper-App gestartet?'); return; }
    serial.writeLine(s.sendLine());
    setState(() => statusText = 'Sende über Flipper: ${s.sendLine()}');
  }

  Future<void> _importIr() async {
    final file = await openFile(acceptedTypeGroups: const [
      XTypeGroup(label: 'Flipper IR', extensions: ['ir'])
    ]);
    if (file == null) return;
    final parsed = Project.parseIrFile(await file.readAsString());
    if (parsed.isEmpty) {
      _snack('Keine gültigen Signale in der Datei gefunden.');
      return;
    }
    var base = file.name.replaceAll(RegExp(r'\.ir$', caseSensitive: false), '');
    if (base.isEmpty) base = 'Importiert';
    var rname = base; var i = 2;
    while (project.remotes.containsKey(rname)) { rname = '$base (importiert $i)'; i++; }
    project.remotes[rname] = parsed;
    await project.save();
    setState(() { selectedRemote = rname; statusText = 'Importiert: ${parsed.length} Signale → $rname'; statusOk = true; });
    _snack('Importiert: ${parsed.length} Signale → $rname');
  }

  Future<void> _export(String remote) async {
    if (!(project.remotes[remote]?.isNotEmpty ?? false)) {
      _snack('Noch keine Signale in dieser Fernbedienung.');
      return;
    }
    final loc = await getSaveLocation(suggestedName: '$remote.ir', acceptedTypeGroups: const [
      XTypeGroup(label: 'Flipper IR', extensions: ['ir'])
    ]);
    if (loc != null) {
      await project.exportIr(remote, loc.path);
      if (mounted) setState(() => statusText = 'Exportiert: ${loc.path}');
    }
  }

  InputDecoration fieldDeco(String label) => InputDecoration(
        labelText: label,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(9)),
      );

  Widget _learnPage() {
    final table = Card(
      child: FlexSignalTable(
        headers: const ['Name', 'Protokoll', 'Adresse', 'Kommando', 'Fernbedienung'],
        selectedIndex: selected == null ? -1 : learned.indexOf(selected!),
        onSelect: (i) => setState(() { selected = learned[i]; nameCtrl.text = named[selected!] ?? selected!.suggestName(); }),
        rows: [for (final s in learned) [named[s] ?? s.suggestName(), s.decoded ? s.proto : 'RAW', s.addrText, s.cmdText, assigned[s] ?? '—']],
      ),
    );
    final editor = Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Signal bearbeiten', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            TextField(controller: nameCtrl, decoration: fieldDeco('Name')),
            const SizedBox(height: 12),
            TextField(controller: remoteCtrl, decoration: fieldDeco('Fernbedienung')),
            const SizedBox(height: 8),
            const SizedBox(height: 16),
            FilledButton.icon(onPressed: _saveSelected, icon: const Icon(Icons.check), label: const Text('Signal übernehmen')),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(onPressed: () => _sendSignal(selected), icon: const Icon(Icons.send), label: const Text('Testsignal senden')),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: FilledButton.tonalIcon(
                onPressed: selected == null ? null : () => _moveSelected(-1),
                icon: const Icon(Icons.arrow_upward), label: const Text('Hoch'),
              )),
              const SizedBox(width: 8),
              Expanded(child: FilledButton.tonalIcon(
                onPressed: selected == null ? null : () => _moveSelected(1),
                icon: const Icon(Icons.arrow_downward), label: const Text('Runter'),
              )),
            ]),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: selected == null ? null : () => setState(() { learned.remove(selected); selected = null; }),
              icon: const Icon(Icons.delete_outline), label: const Text('Auswahl löschen'),
            ),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              onPressed: _newRemote,
              icon: const Icon(Icons.add), label: const Text('Neue Fernbedienung'),
            ),
          ],
        ),
      ),
    );
    final logView = Container(
      decoration: BoxDecoration(color: const Color(0xFF1D192B), borderRadius: BorderRadius.circular(9)),
      padding: const EdgeInsets.all(12),
      child: SingleChildScrollView(
        child: SelectableText(log.isEmpty ? '—' : log.join('\n'),
            style: const TextStyle(color: Color(0xFFA7F3A0), fontFamily: 'monospace', fontSize: 12)),
      ),
    );
    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 900;
      final editorCol = SingleChildScrollView(child: editor);
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Signale', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text('Taste auf der Fernbedienung drücken — das Signal erscheint sofort in der Tabelle.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 8),
            Row(children: [
              Icon(Icons.circle, size: 12, color: statusOk ? Colors.green : Colors.orange),
              const SizedBox(width: 8),
              Expanded(child: Text(statusText, style: TextStyle(fontWeight: FontWeight.w600, color: statusOk ? Colors.green.shade700 : null))),
            ]),
            const SizedBox(height: 12),
            Expanded(
              child: wide
                  ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(child: table),
                      const SizedBox(width: 16),
                      SizedBox(width: 300, child: editorCol),
                    ])
                  : Column(children: [Expanded(child: table), const SizedBox(height: 12), SizedBox(height: 300, child: editorCol)]),
            ),
            const SizedBox(height: 12),
            Text('PROTOKOLL (Flipper ↔ PC)', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            SizedBox(height: 110, child: logView),
          ],
        ),
      );
    });
  }

  Widget _remotesPage() {
    final remotes = project.remotes.keys.toList()..sort();
    if (selectedRemote != null && !project.remotes.containsKey(selectedRemote)) {
      selectedRemote = null;
    }
    final sigs = project.remotes[selectedRemote]?.entries.toList() ?? [];
    // admin state via local controllers stored in widget state through closures on fields below
    return Focus(
      focusNode: remotesFocus,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.delete) {
          adminKey.currentState?.deleteCurrent();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Fernbedienungen', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: remotes.isEmpty
                  ? const Text('Noch keine Fernbedienung gespeichert.')
                  : Wrap(
                      spacing: 10, runSpacing: 10,
                      children: [
                        for (final r in remotes)
                          ChoiceChip(
                            showCheckmark: false,
                            avatar: const Icon(Icons.settings_remote, size: 18),
                            label: Text('$r · ${project.remotes[r]!.length} Signale'),
                            selected: r == selectedRemote,
                            onSelected: (v) => setState(() { selectedRemote = v ? r : null; selectedRemoteSignal = null; }),
                          ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Card(
              child: FlexSignalTable(
                readonly: true,
                headers: const ['Name', 'Protokoll', 'Adresse', 'Kommando'],
                selectedIndex: -1,
                onSelect: (_) {},
                rows: [for (final e in sigs) [e.key, e.value.decoded ? e.value.proto : 'RAW', e.value.addrText, e.value.cmdText]],
              ),
            ),
          ),
          const SizedBox(height: 12),
          _RemoteAdmin(
            key: adminKey,
            project: project,
            currentRemote: selectedRemote,
            currentSignal: selectedRemoteSignal,
            currentSignalName: sigs.where((e) => e.value == selectedRemoteSignal).map((e) => e.key).firstOrNull,
            onChanged: () => setState(() {}),
            onSend: () => _sendSignal(selectedRemoteSignal),
            onEdit: () {
              final r = selectedRemote;
              if (r == null || !project.remotes.containsKey(r)) return;
              for (final e in project.remotes[r]!.entries) {
                if (!learned.contains(e.value)) learned.add(e.value);
                named[e.value] = e.key;
                assigned[e.value] = r;
              }
              remoteCtrl.text = r;
              final first = project.remotes[r]!.values.firstOrNull;
              if (first != null) {
                selected = first;
                nameCtrl.text = named[first] ?? first.suggestName();
              }
              setState(() => _index = 0);
            },
            onExport: () { if (selectedRemote != null) _export(selectedRemote!); },
            onImport: _importIr,
          ),
        ],
      ),
      ),
    );
  }

  Widget _devicePage() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Gerät & Verbindung', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Icon(Icons.usb, color: statusOk ? Colors.green : Colors.orange),
                    const SizedBox(width: 10),
                    Expanded(child: Text(statusText, style: const TextStyle(fontWeight: FontWeight.w600))),
                  ]),
                  const SizedBox(height: 8),
                  Text(serial.portName != null ? 'Port: ${serial.portName}' : 'Port: —',
                      style: Theme.of(context).textTheme.bodyMedium),
                  const SizedBox(height: 16),
                  Wrap(spacing: 12, runSpacing: 12, children: [
                    FilledButton.icon(
                      onPressed: () {
                        if (serial.connected) {
                          setState(() => statusText = 'Bereits verbunden — Verbindung läuft.');
                        } else {
                          _connectLoop();
                        }
                      },
                      icon: const Icon(Icons.refresh), label: const Text('Erneut verbinden'),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: () {
                        if (serial.connected) {
                          serial.writeLine('PING');
                          setState(() => statusText = 'PING gesendet — Antwort (PONG) im Protokoll prüfen');
                        }
                      },
                      icon: const Icon(Icons.send), label: const Text('PING an den Flipper senden'),
                    ),
                  ]),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text('Die Brücken-App muss am Gerät laufen: Apps → Infrared → IR Bridge (Anzeige: USB verbunden). '
              'Nach einem Neustart wechselt der Port (ttyACM0 ↔ ttyACM1) — die App sucht automatisch neu. '
              'Unter Linux: Benutzer in Gruppe „dialout“ (sudo usermod -aG dialout \$USER, dann neu anmelden oder sg dialout nutzen). '
              'Unter Windows genügt der Standard-CDC-Treiber des Flippers.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
      ),
    );
  }

  Widget _helpPage() {
    const text = '1.  Flipper per USB anschließen, am Gerät „IR Bridge“ starten (USB: verbunden).\n\n'
        '2.  Auf „Signale“ eine Taste der Fernbedienung drücken — sie erscheint in der Tabelle.\n\n'
        '3.  Name eintragen (z. B. Power, Vol+, HDMI 1), Fernbedienung wählen oder neu eintippen (z. B. TV).\n\n'
        '4.  „Signal übernehmen“ klicken. Für weitere Tasten wiederholen.\n\n'
        '5.  Test: Signal auswählen → „Signal senden (Test)“ — der Flipper sendet die Taste per IR.\n\n'
        '6.  Unter „Fernbedienungen“ kannst du Fernbedienungen umbenennen, duplizieren, löschen und Signale einzeln bearbeiten, senden oder löschen.\n\n'
        '7.  Export: „Als .ir exportieren“ schreibt eine Standard-Flipper-Datei für die SD-Karte.\n\n'
        'Back-Taste am Flipper beendet die App sauber. Unbekannte Protokolle werden als Roh-Timings übertragen und roh wieder gesendet.';
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Hilfe', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          Expanded(child: Card(child: SingleChildScrollView(padding: const EdgeInsets.all(18), child: Text(text, style: Theme.of(context).textTheme.bodyLarge)))),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            extended: MediaQuery.of(context).size.width >= 1100,
            selectedIndex: _index,
            onDestinationSelected: (i) {
              setState(() => _index = i);
              if (i == 1) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) remotesFocus.requestFocus();
                });
              }
              if (i == 1) setState(() {});
            },
            leading: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Column(children: [
                const Text('🐬', style: TextStyle(fontSize: 26)),
                const SizedBox(height: 8),
                if (MediaQuery.of(context).size.width >= 1100)
                  const Text('IR Bridge', style: TextStyle(fontWeight: FontWeight.bold)),
              ]),
            ),
            trailing: Expanded(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: const SizedBox.shrink(),
                ),
              ),
            ),
            destinations: const [
              NavigationRailDestination(icon: Icon(Icons.sensors_outlined), selectedIcon: Icon(Icons.sensors), label: Text('Signale')),
              NavigationRailDestination(icon: Icon(Icons.settings_remote), selectedIcon: Icon(Icons.settings_remote), label: Text('Fernbedienungen')),
              NavigationRailDestination(icon: Icon(Icons.usb_outlined), selectedIcon: Icon(Icons.usb), label: Text('Gerät & Verbindung')),
              NavigationRailDestination(icon: Icon(Icons.help_outline), selectedIcon: Icon(Icons.help), label: Text('Hilfe')),
            ],
          ),
          VerticalDivider(width: 1, color: Theme.of(context).colorScheme.outlineVariant),
          Expanded(
            child: IndexedStack(
              index: _index,
              children: [_learnPage(), _remotesPage(), _devicePage(), _helpPage()],
            ),
          ),
        ],
      ),
    );
  }
}

class _RemoteAdmin extends StatefulWidget {
  final Project project;
  final String? currentRemote;
  final IrSignal? currentSignal;
  final String? currentSignalName;
  final VoidCallback onChanged;
  final VoidCallback onSend;
  final VoidCallback onEdit;
  final VoidCallback onExport;
  final VoidCallback? onImport;
  const _RemoteAdmin({
    super.key,
    required this.project, required this.currentRemote, required this.currentSignal,
    required this.currentSignalName, required this.onChanged, required this.onSend,
    required this.onEdit, required this.onExport, this.onImport,
  });
  @override State<_RemoteAdmin> createState() => _RemoteAdminState();
}

class _RemoteAdminState extends State<_RemoteAdmin> {
  final ctrl = TextEditingController();

  InputDecoration deco(String hint) => InputDecoration(
        hintText: hint,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(9)),
        filled: true,
      );

  Future<String?> _promptName(String title, String initial) async {
    final c = TextEditingController(text: initial);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: rr(16),
        title: Text(title),
        content: TextField(controller: c, autofocus: true,
            decoration: InputDecoration(
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(9)),
              filled: true,
            )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('OK')),
        ],
      ),
    );
    return ok == true ? c.text.trim() : null;
  }

  Future<void> deleteCurrent() async {
    final r = widget.currentRemote;
    if (r == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.enter ||
               event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
            Navigator.pop(c, true);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: AlertDialog(
          shape: rr(16),
          title: const Text('Wirklich löschen?'),
          content: Text('Fernbedienung \u201e$r\u201c mit allen Signalen löschen?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Abbrechen')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Löschen')),
          ],
        ),
      ),
    );
    if (ok == true) {
      widget.project.remotes.remove(r);
      await widget.project.save();
      widget.onChanged();
    }
  }

  Future<void> _confirm(String title, String msg) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        shape: rr(16),
        title: Text(title),
        content: Text(msg),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Löschen')),
        ],
      ),
    );
    if (ok == true) {}
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.currentRemote;
    final sn = widget.currentSignalName;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text('Fernbedienung verwalten', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(width: 16),
            Expanded(child:
            Wrap(spacing: 10, runSpacing: 10, children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(64, 34), padding: const EdgeInsets.symmetric(horizontal: 12)),
                onPressed: r == null ? null : widget.onEdit,
                icon: const Icon(Icons.edit_note), label: const Text('Bearbeiten'),
              ),
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(minimumSize: const Size(64, 34), padding: const EdgeInsets.symmetric(horizontal: 12)),
                onPressed: r == null ? null : () async {
                  final nn = await _promptName('Fernbedienung umbenennen', r);
                  if (nn == null || nn.isEmpty || nn == r || widget.project.remotes.containsKey(nn)) return;
                  widget.project.remotes[nn] = widget.project.remotes.remove(r)!;
                  await widget.project.save();
                  widget.onChanged();
                },
                icon: const Icon(Icons.edit), label: const Text('Umbenennen'),
              ),
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(minimumSize: const Size(64, 34), padding: const EdgeInsets.symmetric(horizontal: 12)),
                onPressed: r == null ? null : () async {
                  final nn0 = await _promptName('Fernbedienung duplizieren', '$r (Kopie)');
                  if (nn0 == null || nn0.isEmpty) return;
                  var nn = nn0; final base = nn; var i = 2;
                  while (widget.project.remotes.containsKey(nn)) { nn = '$base $i'; i++; }
                  widget.project.remotes[nn] = Map.of(widget.project.remotes[r]!);
                  await widget.project.save();
                  widget.onChanged();
                },
                icon: const Icon(Icons.copy), label: const Text('Duplizieren'),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(64, 34), padding: const EdgeInsets.symmetric(horizontal: 12)),
                onPressed: r == null ? null : widget.onExport,
                icon: const Icon(Icons.download), label: const Text('Exportieren'),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(64, 34), padding: const EdgeInsets.symmetric(horizontal: 12)),
                onPressed: widget.onImport,
                icon: const Icon(Icons.upload), label: const Text('Importieren'),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(64, 34), padding: const EdgeInsets.symmetric(horizontal: 12)),
                onPressed: r == null ? null : deleteCurrent,
                icon: const Icon(Icons.delete_outline), label: const Text('Löschen'),
              ),
            ]),
            ),
          ],
        ),
      ),
    );
  }
}
