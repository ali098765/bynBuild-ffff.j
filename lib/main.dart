import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _ch = MethodChannel('dub/native');
const _ev = EventChannel('dub/events');
final msgKey = GlobalKey<ScaffoldMessengerState>();

void toast(String m) => msgKey.currentState
  ?..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 4)));

const Map<String, dynamic> kDefaults = {
  'dialect': 'iraqi', 'output': 'both', 'showOriginal': false, 'source': 'system',
  'dubVol': 1.0, 'origVol': 1.0, 'dubMute': false, 'origMute': false,
  'autoDuck': true, 'duckLevel': 0.3, 'voice': 'male', 'speed': 1.0, 'sensitive': false,
  'fontFamily': 'sans-serif', 'fontSize': 20.0, 'textColor': 0xFFFFFF, 'bgColor': 0x000000,
  'textAlpha': 1.0, 'bgAlpha': 0.55, 'outline': true, 'lines': 2, 'keepLast': true,
  'subsVisible': true, 'corner': 3, 'locked': false, 'hideOnTouch': true,
  'logMax': 200, 'theme': 'system',
};

const styleKeys = ['fontFamily', 'fontSize', 'textColor', 'bgColor', 'textAlpha', 'bgAlpha', 'outline', 'lines', 'keepLast'];

final List<Map<String, dynamic>> builtinProfiles = [
  {'name': 'يوتيوب', 'fontFamily': 'sans-serif', 'fontSize': 20.0, 'textColor': 0xFFFFFF, 'bgColor': 0x000000,
   'textAlpha': 1.0, 'bgAlpha': 0.6, 'outline': false, 'lines': 2, 'keepLast': true},
  {'name': 'فيلم', 'fontFamily': 'serif', 'fontSize': 24.0, 'textColor': 0xFFEB3B, 'bgColor': 0x000000,
   'textAlpha': 1.0, 'bgAlpha': 0.0, 'outline': true, 'lines': 2, 'keepLast': true},
];

class Ctl extends ChangeNotifier {
  Map<String, dynamic> s = Map<String, dynamic>.from(kDefaults);
  List<Map<String, dynamic>> profiles = [];
  String apiKey = '';
  String model = '';
  String activeProfile = '';
  bool ready = false, starting = false, running = false, paused = false, testing = false;
  String conn = 'disconnected';
  int latency = 0;
  String? lastError;
  List<Map<String, dynamic>> log = [];
  Timer? _deb;

  double d(String k) => (s[k] as num).toDouble();
  int i(String k) => (s[k] as num).toInt();
  bool b(String k) => s[k] == true;
  String t(String k) => s[k].toString();

  Future<void> init() async {
    try {
      final all = Map<String, dynamic>.from(await _ch.invokeMethod('getAll'));
      s = {...kDefaults, ...Map<String, dynamic>.from(jsonDecode(all['settings'] ?? '{}'))};
      profiles = (jsonDecode(all['profiles'] ?? '[]') as List).map((e) => Map<String, dynamic>.from(e)).toList();
      apiKey = (all['apiKey'] ?? '').toString();
      model = (all['model'] ?? '').toString();
    } catch (_) {}
    _ev.receiveBroadcastStream().listen(_onEvent, onError: (_) {});
    try {
      _applyStatus(Map<String, dynamic>.from(await _ch.invokeMethod('status')));
    } catch (_) {}
    await refreshLog();
    ready = true;
    notifyListeners();
  }

  void _applyStatus(Map<String, dynamic> m) {
    running = m['running'] == true;
    paused = m['paused'] == true;
    conn = (m['conn'] ?? 'disconnected').toString();
    latency = (m['latency'] as num?)?.toInt() ?? 0;
    lastError = m['error'] as String?;
  }

  void _onEvent(dynamic e) {
    if (e is! Map) return;
    final m = Map<String, dynamic>.from(e);
    switch (m['type']) {
      case 'status':
        _applyStatus(m);
        break;
      case 'error':
        lastError = m['msg']?.toString();
        toast(lastError ?? 'خطأ');
        break;
      case 'warn':
        toast(m['msg'].toString());
        return;
      case 'log':
        refreshLog();
        return;
      case 'settings':
        try {
          s = {...s, ...Map<String, dynamic>.from(jsonDecode(m['json']))};
        } catch (_) {}
        break;
    }
    notifyListeners();
  }

  Future<void> _save(String key, String value) async {
    try {
      await _ch.invokeMethod('save', {'key': key, 'value': value});
    } catch (_) {}
  }

  void _persist() {
    _deb?.cancel();
    _deb = Timer(const Duration(milliseconds: 150), () => _save('settings', jsonEncode(s)));
  }

  void set(String k, dynamic v) {
    s[k] = v;
    if (styleKeys.contains(k)) activeProfile = '';
    notifyListeners();
    _persist();
    if (k == 'logMax') _ch.invokeMethod('trimLog', {'max': v}).catchError((_) {});
  }

  Future<void> reset() async {
    s = Map<String, dynamic>.from(kDefaults);
    activeProfile = '';
    notifyListeners();
    await _save('settings', jsonEncode(s));
    toast('تمت استعادة الإعدادات الافتراضية');
  }

  // ---- profiles
  List<Map<String, dynamic>> get allProfiles => [...builtinProfiles, ...profiles];

  void applyProfile(Map<String, dynamic> p) {
    for (final k in styleKeys) {
      if (p.containsKey(k)) s[k] = p[k];
    }
    activeProfile = p['name'].toString();
    notifyListeners();
    _persist();
  }

  Future<void> saveProfile(String name) async {
    name = name.trim();
    if (name.isEmpty) return;
    final p = <String, dynamic>{'name': name, for (final k in styleKeys) k: s[k]};
    profiles.removeWhere((e) => e['name'] == name);
    profiles.add(p);
    activeProfile = name;
    notifyListeners();
    await _save('profiles', jsonEncode(profiles));
  }

  Future<void> deleteProfile(String name) async {
    profiles.removeWhere((e) => e['name'] == name);
    if (activeProfile == name) activeProfile = '';
    notifyListeners();
    await _save('profiles', jsonEncode(profiles));
  }

  // ---- key / model
  Future<void> saveKey(String k, String m) async {
    apiKey = k.trim();
    model = m.trim();
    await _save('apiKey', apiKey);
    await _save('model', model);
    notifyListeners();
  }

  /// Returns an error message or null when the key is valid and a Live model is available.
  Future<String?> checkKey() async {
    if (apiKey.isEmpty) return 'أدخل مفتاح Gemini API أولاً';
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await c.getUrl(Uri.parse('https://generativelanguage.googleapis.com/v1beta/models?pageSize=200&key=$apiKey'));
      final res = await req.close().timeout(const Duration(seconds: 15));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 200) {
        final list = (jsonDecode(body)['models'] as List?) ?? [];
        final live = <String>[];
        for (final m in list) {
          final methods = (m['supportedGenerationMethods'] as List?) ?? [];
          if (methods.contains('bidiGenerateContent')) live.add((m['name'] as String).replaceFirst('models/', ''));
        }
        if (live.isEmpty) return 'المفتاح صالح لكن لا يوجد نموذج Live متاح لحسابك';
        if (model.isEmpty || !live.contains(model)) {
          final na = live.where((e) => e.contains('native-audio')).toList()..sort();
          model = na.isNotEmpty ? na.last : (live..sort()).last;
          await _save('model', model);
          notifyListeners();
        }
        return null;
      }
      var msg = '';
      try {
        msg = (jsonDecode(body)['error']['message'] ?? '').toString();
      } catch (_) {}
      if (res.statusCode == 429) return 'انتهى حد الاستخدام (Quota). حاول لاحقاً.';
      if (res.statusCode == 401 || res.statusCode == 403 || msg.contains('API key')) return 'مفتاح API غير صالح';
      return 'خطأ ${res.statusCode}: $msg';
    } on SocketException {
      return 'لا يوجد اتصال بالإنترنت';
    } on TimeoutException {
      return 'انتهت مهلة الاتصال بالإنترنت';
    } catch (e) {
      return 'تعذر الاختبار: $e';
    } finally {
      c.close();
    }
  }

  Future<void> testKey() async {
    testing = true;
    notifyListeners();
    final err = await checkKey();
    testing = false;
    notifyListeners();
    toast(err ?? 'المفتاح صالح ✓ النموذج: $model');
  }

  // ---- run control
  Future<void> start() async {
    if (apiKey.isEmpty) {
      toast('أدخل مفتاح Gemini API من تبويب الإعدادات أولاً');
      return;
    }
    starting = true;
    notifyListeners();
    try {
      final p = Map<String, dynamic>.from(await _ch.invokeMethod('perms'));
      if (p['mic'] != true) {
        toast('إذن الميكروفون/التسجيل مطلوب لالتقاط الصوت');
        return;
      }
      if (p['overlay'] != true) {
        await _ch.invokeMethod('overlaySettings');
        toast('فعّل «العرض فوق التطبيقات الأخرى» لهذا التطبيق ثم ارجع واضغط تشغيل');
        return;
      }
      final err = await checkKey();
      if (err != null) {
        toast(err);
        return;
      }
      await _ch.invokeMethod('start', {'source': s['source']});
    } on PlatformException catch (e) {
      toast(e.code == 'PROJECTION_DENIED'
          ? 'رُفض إذن التقاط صوت النظام. أعد المحاولة أو اختر «الميكروفون».'
          : (e.message ?? e.code));
    } catch (e) {
      toast('تعذر البدء: $e');
    } finally {
      starting = false;
      notifyListeners();
    }
  }

  Future<void> stop() async {
    try {
      await _ch.invokeMethod('stop');
    } catch (_) {}
  }

  Future<void> togglePause() async {
    try {
      await _ch.invokeMethod('ctl', {'a': 'pause', 'v': !paused});
    } catch (_) {}
  }

  // ---- log
  Future<void> refreshLog() async {
    try {
      final r = await _ch.invokeMethod<String>('getLog');
      log = (jsonDecode(r ?? '[]') as List).map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (_) {}
    notifyListeners();
  }

  String logText() {
    final sb = StringBuffer();
    for (final e in log) {
      sb.writeln('[${e['t']}] [${e['d'] == 'iraqi' ? 'عراقية' : 'فصحى'}]');
      if ((e['o'] ?? '').toString().isNotEmpty) sb.writeln('الأصل: ${e['o']}');
      sb.writeln('الترجمة: ${e['tr']}');
      sb.writeln();
    }
    return sb.toString();
  }

  Future<void> clearLog() async {
    await _ch.invokeMethod('clearLog');
    await refreshLog();
  }
}

final ctl = Ctl();

void main() => runApp(const DubApp());

class DubApp extends StatefulWidget {
  const DubApp({super.key});
  @override
  State<DubApp> createState() => _DubAppState();
}

class _DubAppState extends State<DubApp> {
  @override
  void initState() {
    super.initState();
    ctl.init();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ctl,
      builder: (context, _) {
        final tm = {'dark': ThemeMode.dark, 'light': ThemeMode.light}[ctl.t('theme')] ?? ThemeMode.system;
        return MaterialApp(
          scaffoldMessengerKey: msgKey,
          debugShowCheckedModeBanner: false,
          title: 'دبلجة فورية',
          themeMode: tm,
          theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.teal),
          darkTheme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.teal, brightness: Brightness.dark),
          builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
          home: const HomePage(),
        );
      },
    );
  }
}

// ------------------------------------------------------------ helpers
Widget card(String title, List<Widget> kids) => Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (title.isNotEmpty)
            Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16))),
          ...kids,
        ]),
      ),
    );

Widget seg(String k, Map<String, String> opts, {bool enabled = true}) => SizedBox(
      width: double.infinity,
      child: SegmentedButton<String>(
        showSelectedIcon: false,
        segments: [for (final e in opts.entries) ButtonSegment(value: e.key, label: Text(e.value, style: const TextStyle(fontSize: 13)))],
        selected: {ctl.t(k)},
        onSelectionChanged: enabled ? (v) => ctl.set(k, v.first) : null,
      ),
    );

Widget sw(String k, String label, {String? sub}) => SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      subtitle: sub == null ? null : Text(sub, style: const TextStyle(fontSize: 12)),
      value: ctl.b(k),
      onChanged: (v) => ctl.set(k, v),
    );

Widget sl(String k, String label, double mn, double mx, {int? div, String Function(double)? fmt, bool asInt = false}) {
  final v = ctl.d(k).clamp(mn, mx).toDouble();
  return Column(children: [
    Row(children: [Text(label), const Spacer(), Text(fmt != null ? fmt(v) : v.toStringAsFixed(1))]),
    Slider(value: v, min: mn, max: mx, divisions: div, onChanged: (x) => ctl.set(k, asInt ? x.round() : x)),
  ]);
}

const palette = [0xFFFFFF, 0x000000, 0xFFEB3B, 0xFF9800, 0xF44336, 0xE91E63, 0x9C27B0, 0x3F51B5, 0x03A9F4, 0x00BCD4, 0x4CAF50, 0x8BC34A, 0x795548, 0x9E9E9E];

Widget colorPick(String k, String label) {
  final v = ctl.i(k);
  Widget ch(String n, int shift) => Slider(
        value: ((v >> shift) & 255).toDouble(),
        min: 0,
        max: 255,
        activeColor: {'r': Colors.red, 'g': Colors.green, 'b': Colors.blue}[n],
        onChanged: (x) => ctl.set(k, (v & ~(255 << shift)) | (x.round() << shift)),
      );
  return ExpansionTile(
    tilePadding: EdgeInsets.zero,
    title: Text(label),
    trailing: CircleAvatar(radius: 12, backgroundColor: Color(0xFF000000 | v)),
    children: [
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final c in palette)
          GestureDetector(
            onTap: () => ctl.set(k, c),
            child: CircleAvatar(
                radius: 14,
                backgroundColor: Colors.grey,
                child: CircleAvatar(radius: v == c ? 10 : 13, backgroundColor: Color(0xFF000000 | c))),
          ),
      ]),
      ch('r', 16),
      ch('g', 8),
      ch('b', 0),
    ],
  );
}

const fonts = {
  'sans-serif': 'افتراضي', 'serif': 'سيريف', 'monospace': 'أحادي',
  'sans-serif-condensed': 'ضيّق', 'casual': 'كاجوال', 'cursive': 'يدوي',
};

// ------------------------------------------------------------ home page
class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int tab = 0;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ctl,
      builder: (context, _) {
        final pages = [_home(context), _sound(), _widgetTab(context), _logTab(context), const SettingsPage()];
        return Scaffold(
          appBar: AppBar(title: const Text('دبلجة فورية'), centerTitle: true),
          body: SafeArea(child: pages[tab]),
          bottomNavigationBar: NavigationBar(
            selectedIndex: tab,
            onDestinationSelected: (i) => setState(() => tab = i),
            destinations: const [
              NavigationDestination(icon: Icon(Icons.play_circle_outline), label: 'تشغيل'),
              NavigationDestination(icon: Icon(Icons.volume_up_outlined), label: 'الصوت'),
              NavigationDestination(icon: Icon(Icons.subtitles_outlined), label: 'الويدجت'),
              NavigationDestination(icon: Icon(Icons.history), label: 'السجل'),
              NavigationDestination(icon: Icon(Icons.settings_outlined), label: 'الإعدادات'),
            ],
          ),
        );
      },
    );
  }

  Widget _home(BuildContext context) {
    final c = ctl;
    final connColor = !c.running
        ? Colors.grey
        : c.conn == 'connected' ? Colors.green : c.conn == 'disconnected' ? Colors.red : Colors.orange;
    final connTxt = !c.running
        ? 'متوقف'
        : ({'connected': 'متصل', 'connecting': 'جارٍ الاتصال…', 'reconnecting': 'يعيد الاتصال…', 'disconnected': 'منقطع'}[c.conn] ?? c.conn);
    final lat = c.latency;
    final latColor = lat == 0 ? Colors.grey : lat < 1500 ? Colors.green : lat < 3500 ? Colors.orange : Colors.red;
    return ListView(padding: const EdgeInsets.all(12), children: [
      card('', [
        Row(children: [
          Icon(Icons.circle, color: connColor, size: 14),
          const SizedBox(width: 8),
          Text(connTxt, style: const TextStyle(fontWeight: FontWeight.bold)),
          if (c.running && c.paused) const Text('  • متوقف مؤقتاً'),
          const Spacer(),
          Icon(Icons.speed, color: latColor, size: 18),
          const SizedBox(width: 4),
          Text(lat == 0 ? 'التأخير: —' : 'التأخير: ${(lat / 1000).toStringAsFixed(1)} ث', style: TextStyle(color: latColor)),
        ]),
        if (c.lastError != null && c.lastError!.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(c.lastError!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
      ]),
      Row(children: [
        Expanded(
          child: FilledButton.icon(
            onPressed: c.starting ? null : (c.running ? c.stop : c.start),
            icon: Icon(c.running ? Icons.stop : Icons.play_arrow),
            label: Text(c.running ? 'إيقاف كامل' : (c.starting ? 'جارٍ التحضير…' : 'ابدأ الدبلجة')),
            style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
          ),
        ),
        if (c.running) ...[
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: c.togglePause,
              icon: Icon(c.paused ? Icons.play_arrow : Icons.pause),
              label: Text(c.paused ? 'استئناف' : 'إيقاف مؤقت'),
              style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
            ),
          ),
        ],
      ]),
      const SizedBox(height: 12),
      card('مصدر الصوت', [
        seg('source', {'system': 'صوت النظام (فيديو/تطبيق)', 'mic': 'الميكروفون'}, enabled: !c.running),
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Text('صوت النظام يحتاج أندرويد 10+ وبعض التطبيقات تمنع التقاط صوتها. الميكروفون يلتقط الصوت من السماعة.',
              style: TextStyle(fontSize: 12)),
        ),
      ]),
      card('اللهجة', [seg('dialect', {'iraqi': 'عراقية', 'msa': 'فصحى'})]),
      card('وضع الإخراج', [
        seg('output', {'both': 'الاثنان', 'audio': 'صوت فقط', 'text': 'ترجمة مكتوبة'}),
        sw('showOriginal', 'إظهار النص الأصلي مع المترجم'),
      ]),
    ]);
  }

  Widget _sound() {
    final c = ctl;
    return ListView(padding: const EdgeInsets.all(12), children: [
      card('صوت المترجم', [
        seg('voice', {'male': 'رجالي', 'female': 'نسائي'}),
        sl('speed', 'سرعة الدبلجة', 0.7, 1.5, div: 16, fmt: (v) => '${v.toStringAsFixed(2)}x'),
        sw('sensitive', 'رفع حساسية الجمل الهادئة والهمس'),
      ]),
      card('مستويات الصوت', [
        Row(children: [
          Expanded(child: sl('dubVol', 'صوت الدبلجة', 0, 1, fmt: (v) => '${(v * 100).round()}%')),
          IconButton(
              onPressed: () => c.set('dubMute', !c.b('dubMute')),
              icon: Icon(c.b('dubMute') ? Icons.volume_off : Icons.volume_up, color: c.b('dubMute') ? Colors.red : null)),
        ]),
        Row(children: [
          Expanded(child: sl('origVol', 'الصوت الأصلي', 0, 1, fmt: (v) => '${(v * 100).round()}%')),
          IconButton(
              onPressed: () => c.set('origMute', !c.b('origMute')),
              icon: Icon(c.b('origMute') ? Icons.volume_off : Icons.volume_up, color: c.b('origMute') ? Colors.red : null)),
        ]),
        sw('autoDuck', 'خفض صوت الفيديو الأصلي تلقائياً أثناء الدبلجة'),
        if (c.b('autoDuck')) sl('duckLevel', 'مستوى الخفض', 0.05, 0.8, fmt: (v) => '${(v * 100).round()}%'),
        const Text(
            'ملاحظة: الصوت الأصلي يُضبط عبر مستوى صوت الوسائط في النظام (الكتم = أدنى مستوى) لأن التطبيقات الأخرى لا تسمح بالتحكم بصوتها بشكل منفصل. يُستعاد مستوى الصوت عند الإيقاف.',
            style: TextStyle(fontSize: 12)),
      ]),
    ]);
  }

  Widget _preview() {
    final c = ctl;
    final fam = c.t('fontFamily');
    final base = TextStyle(fontFamily: fam, fontSize: c.d('fontSize'), height: 1.35);
    const sample = 'هاي هي معاينة الترجمة المباشرة، تظهر بنفس الخط واللون والشفافية اللي تختارها فوق الفيديو.';
    final fill = Text(sample,
        textAlign: TextAlign.center, maxLines: c.i('lines'), overflow: TextOverflow.ellipsis,
        style: base.copyWith(color: Color(0xFF000000 | c.i('textColor')).withOpacity(c.d('textAlpha'))));
    final stroke = Text(sample,
        textAlign: TextAlign.center, maxLines: c.i('lines'), overflow: TextOverflow.ellipsis,
        style: base.copyWith(foreground: Paint()..style = PaintingStyle.stroke..strokeWidth = 3..color = Colors.black));
    return Container(
      height: 170,
      decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          gradient: const LinearGradient(colors: [Color(0xFF455A64), Color(0xFF263238)], begin: Alignment.topLeft, end: Alignment.bottomRight)),
      alignment: Alignment.bottomCenter,
      padding: const EdgeInsets.all(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
            color: Color(0xFF000000 | c.i('bgColor')).withOpacity(c.d('bgAlpha')), borderRadius: BorderRadius.circular(12)),
        child: c.b('outline') ? Stack(children: [stroke, fill]) : fill,
      ),
    );
  }

  Widget _widgetTab(BuildContext context) {
    final c = ctl;
    return ListView(padding: const EdgeInsets.all(12), children: [
      card('معاينة مباشرة', [_preview()]),
      card('الأشكال الجاهزة', [
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final p in c.allProfiles)
            InputChip(
              label: Text(p['name'].toString()),
              selected: c.activeProfile == p['name'],
              onPressed: () => c.applyProfile(p),
              onDeleted: c.profiles.any((e) => e['name'] == p['name']) ? () => c.deleteProfile(p['name'].toString()) : null,
            ),
        ]),
        TextButton.icon(onPressed: () => _saveDialog(context), icon: const Icon(Icons.save_outlined), label: const Text('حفظ الشكل الحالي كشكل جديد')),
      ]),
      card('النص', [
        Row(children: [
          const Text('نوع الخط'),
          const SizedBox(width: 12),
          Expanded(
            child: DropdownButton<String>(
              isExpanded: true,
              value: fonts.containsKey(c.t('fontFamily')) ? c.t('fontFamily') : 'sans-serif',
              items: [for (final e in fonts.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => c.set('fontFamily', v),
            ),
          ),
        ]),
        sl('fontSize', 'حجم الخط', 12, 40, div: 28, fmt: (v) => v.round().toString()),
        colorPick('textColor', 'لون النص'),
        sl('textAlpha', 'شفافية النص', 0.2, 1, fmt: (v) => '${(v * 100).round()}%'),
        sw('outline', 'ظل / إطار واضح فوق الفيديو'),
        const Text('عدد الأسطر المعروضة'),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<int>(
            showSelectedIcon: false,
            segments: const [ButtonSegment(value: 1, label: Text('1')), ButtonSegment(value: 2, label: Text('2')), ButtonSegment(value: 3, label: Text('3'))],
            selected: {c.i('lines')},
            onSelectionChanged: (v) => c.set('lines', v.first),
          ),
        ),
        sw('keepLast', 'الاحتفاظ بآخر جملة عند الإيقاف المؤقت'),
      ]),
      card('الخلفية', [
        colorPick('bgColor', 'لون الخلفية'),
        sl('bgAlpha', 'شفافية الخلفية', 0, 1, fmt: (v) => '${(v * 100).round()}%'),
      ]),
      card('سلوك الويدجت', [
        sw('subsVisible', 'إظهار الترجمة المكتوبة'),
        sw('locked', 'قفل موقع الويدجت (منع السحب بالخطأ)'),
        sw('hideOnTouch', 'إخفاء مؤقت عند لمس الشاشة'),
        const Text('الزاوية'),
        Wrap(spacing: 8, children: [
          for (final e in {0: 'أعلى يسار', 1: 'أعلى يمين', 2: 'أسفل يسار', 3: 'أسفل يمين'}.entries)
            ChoiceChip(label: Text(e.value), selected: c.i('corner') == e.key, onSelected: (_) => c.set('corner', e.key)),
        ]),
        const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('اسحب الويدجت لأي مكان. أزرار الويدجت: ⏸ إيقاف مؤقت، 🔊 كتم الدبلجة، 💬 إظهار/إخفاء الترجمة، عراقي/فصحى، 🔒 قفل، 📍 تبديل الزاوية، ⏹ إيقاف.',
                style: TextStyle(fontSize: 12))),
      ]),
    ]);
  }

  Future<void> _saveDialog(BuildContext context) async {
    final tc = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('اسم الشكل'),
        content: TextField(controller: tc, autofocus: true, decoration: const InputDecoration(hintText: 'مثال: أنمي')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, tc.text), child: const Text('حفظ')),
        ],
      ),
    );
    if (name != null && name.trim().isNotEmpty) {
      await ctl.saveProfile(name);
      toast('تم حفظ الشكل «${name.trim()}»');
    }
  }

  Widget _logTab(BuildContext context) {
    final c = ctl;
    final items = c.log.reversed.toList();
    return ListView(padding: const EdgeInsets.all(12), children: [
      card('أدوات السجل (${c.log.length} جملة)', [
        Wrap(spacing: 8, runSpacing: 4, children: [
          ActionChip(
              avatar: const Icon(Icons.copy, size: 16),
              label: const Text('نسخ آخر جملة'),
              onPressed: () {
                if (c.log.isEmpty) return toast('السجل فارغ');
                Clipboard.setData(ClipboardData(text: c.log.last['tr'].toString()));
                toast('تم النسخ');
              }),
          ActionChip(
              avatar: const Icon(Icons.copy_all, size: 16),
              label: const Text('نسخ الكل'),
              onPressed: () {
                if (c.log.isEmpty) return toast('السجل فارغ');
                Clipboard.setData(ClipboardData(text: c.logText()));
                toast('تم نسخ السجل كاملاً');
              }),
          ActionChip(
              avatar: const Icon(Icons.share, size: 16),
              label: const Text('مشاركة'),
              onPressed: () {
                if (c.log.isEmpty) return toast('السجل فارغ');
                _ch.invokeMethod('share', {'text': c.logText()});
              }),
          ActionChip(
              avatar: const Icon(Icons.file_download, size: 16),
              label: const Text('تصدير .txt'),
              onPressed: () async {
                if (c.log.isEmpty) return toast('السجل فارغ');
                try {
                  final ok = await _ch.invokeMethod('export', {'text': c.logText()});
                  if (ok == true) toast('تم حفظ الملف');
                } catch (e) {
                  toast('فشل التصدير: $e');
                }
              }),
          ActionChip(
              avatar: const Icon(Icons.delete_outline, size: 16),
              label: const Text('حذف السجل'),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('حذف السجل؟'),
                    content: const Text('سيتم حذف كل الجمل المحفوظة.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
                      FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
                    ],
                  ),
                );
                if (ok == true) c.clearLog();
              }),
        ]),
        Row(children: [
          const Text('الحد الأقصى للسجل'),
          const Spacer(),
          DropdownButton<int>(
            value: [50, 100, 200, 500, 1000].contains(c.i('logMax')) ? c.i('logMax') : 200,
            items: [for (final n in [50, 100, 200, 500, 1000]) DropdownMenuItem(value: n, child: Text('$n'))],
            onChanged: (v) => c.set('logMax', v),
          ),
        ]),
      ]),
      if (items.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('لا توجد ترجمات بعد'))),
      for (final e in items)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${e['t']}  •  ${e['d'] == 'iraqi' ? 'عراقية' : 'فصحى'}',
                  style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.primary)),
              const SizedBox(height: 4),
              SelectableText(e['tr'].toString(), style: const TextStyle(fontSize: 16)),
              if ((e['o'] ?? '').toString().isNotEmpty)
                Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(e['o'].toString(), textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 12, color: Colors.grey))),
            ]),
          ),
        ),
    ]);
  }
}

// ------------------------------------------------------------ settings
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final kc = TextEditingController();
  final mc = TextEditingController();
  bool hide = true;
  bool inited = false;

  @override
  Widget build(BuildContext context) {
    final c = ctl;
    if (!inited && c.ready) {
      kc.text = c.apiKey;
      mc.text = c.model;
      inited = true;
    }
    return ListView(padding: const EdgeInsets.all(12), children: [
      card('مفتاح Gemini API', [
        TextField(
          controller: kc,
          obscureText: hide,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(
              labelText: 'API Key',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(icon: Icon(hide ? Icons.visibility : Icons.visibility_off), onPressed: () => setState(() => hide = !hide))),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: mc,
          textDirection: TextDirection.ltr,
          decoration: const InputDecoration(
              labelText: 'النموذج (يُكتشف تلقائياً عند الاختبار)', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
              child: FilledButton(
                  onPressed: () async {
                    await c.saveKey(kc.text, mc.text);
                    toast('تم حفظ المفتاح');
                  },
                  child: const Text('حفظ'))),
          const SizedBox(width: 8),
          Expanded(
              child: OutlinedButton(
                  onPressed: c.testing
                      ? null
                      : () async {
                          await c.saveKey(kc.text, mc.text);
                          await c.testKey();
                          mc.text = c.model;
                        },
                  child: Text(c.testing ? 'جارٍ الاختبار…' : 'اختبار المفتاح'))),
        ]),
        const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('يُحفظ المفتاح على جهازك فقط ويُستخدم للاتصال المباشر بـ Gemini.', style: TextStyle(fontSize: 12))),
      ]),
      card('المظهر', [seg('theme', {'system': 'حسب النظام', 'light': 'فاتح', 'dark': 'داكن'})]),
      card('الإعدادات', [
        OutlinedButton.icon(
          onPressed: () async {
            final ok = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('استعادة الإعدادات الافتراضية؟'),
                content: const Text('لن يتم حذف مفتاح API ولا الأشكال المحفوظة.'),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
                  FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('استعادة')),
                ],
              ),
            );
            if (ok == true) c.reset();
          },
          icon: const Icon(Icons.restore),
          label: const Text('استعادة الإعدادات الافتراضية'),
        ),
        const Padding(padding: EdgeInsets.only(top: 8), child: Text('تُحفظ كل الإعدادات والأشكال تلقائياً.', style: TextStyle(fontSize: 12))),
      ]),
    ]);
  }
}
