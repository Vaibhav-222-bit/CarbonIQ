import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:file_saver/file_saver.dart';
import 'api.dart';

const ink = Color(0xff142b30),
    canvas = Color(0xfff2f5f2),
    paper = Color(0xffffffff);
const forest = Color(0xff163b36),
    jade = Color(0xff137b66),
    lime = Color(0xffc6f079);
const soft = Color(0xff667a7a), edge = Color(0xffdce5e0);
void main() => runApp(const CarbonIQ());

class CarbonIQ extends StatelessWidget {
  const CarbonIQ({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'CarbonIQ',
      theme: ThemeData(
          useMaterial3: true,
          scaffoldBackgroundColor: canvas,
          colorScheme: ColorScheme.fromSeed(
              seedColor: jade, primary: jade, surface: paper),
          inputDecorationTheme: InputDecorationTheme(
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              filled: true,
              fillColor: paper),
          textTheme: const TextTheme(bodyMedium: TextStyle(color: ink))),
      home: const Workspace());
}

class Field {
  final String label, initial;
  final List<String>? options;
  final bool obscure, optional;
  const Field(this.label,
      {this.initial = '',
      this.options,
      this.obscure = false,
      this.optional = false});
}

class Workspace extends StatefulWidget {
  const Workspace({super.key});
  @override
  State<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<Workspace> {
  final api = CarbonClient();
  J? user;
  J summary = {}, ml = {}, optimization = {};
  List<J> rows = [],
      factors = [],
      projects = [],
      reports = [],
      recommendations = [],
      credits = [];
  String page = 'Overview',
      breakdown = 'Departments',
      periodFilter = 'All periods';
  bool busy = false;
  bool hasMore = false;
  J? filteredSummary;
  J get viewSummary => filteredSummary ?? summary;
  String? error;
  @override
  void initState() {
    super.initState();
    api.onSessionExpired = () {
      if (mounted) clearSession();
    };
  }
  final pages = [
    'Overview',
    'Activity data',
    'AI intelligence',
    'Reduction projects',
    'MRV reports',
    'Carbon credits',
    'Administration'
  ];
  String get role => user?['role'] ?? '';
  String get department => user?['department'] ?? '';
  List<String> get navigation =>
      pages.where((p) => p != 'Administration' || role == 'admin').toList();
  List<J> list(dynamic v) =>
      (v as List).map((x) => Map<String, dynamic>.from(x as Map)).toList();
  String fmt(dynamic n, [int digits = 2]) =>
      n is num ? n.toStringAsFixed(digits) : '—';
  String get today => DateTime.now().toIso8601String().substring(0, 10);
  void notice(Object e) {
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', ''))));
  }

  Future<void> run(Future<void> Function() fn) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await fn();
    } catch (e) {
      notice(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> refresh() async {
    final session = api.token;
    final data = await Future.wait([
      api.call('summary'),
      api.call('activities'),
      api.call('factors'),
      api.call('projects'),
      api.call('reports'),
      api.call('credits')
    ]);
    if (!mounted || session != api.token) return;
    setState(() {
      summary = Map<String, dynamic>.from(data[0]);
      filteredSummary = null;
      periodFilter = 'All periods';
      rows = list(data[1]);
      hasMore = rows.length == 200;
      factors = list(data[2]);
      projects = list(data[3]);
      reports = list(data[4]);
      credits = list(data[5]);
    });
  }

  Future<J?> form(String title, Map<String, Field> fields,
      {String submit = 'Continue'}) async {
    final values = {
      for (final e in fields.entries)
        e.key: e.value.initial.isNotEmpty
            ? e.value.initial
            : (e.value.options?.firstOrNull ?? '')
    };
    final controllers = {
      for (final e in fields.entries)
        if (e.value.options == null)
          e.key: TextEditingController(text: values[e.key])
    };
    final result = await showDialog<J>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
                    title: Text(title),
                    content: SizedBox(
                        width: 440,
                        child: SingleChildScrollView(
                            child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                              for (final e in fields.entries)
                                Padding(
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: e.value.options == null
                                        ? TextField(
                                            controller: controllers[e.key],
                                            obscureText: e.value.obscure,
                                            decoration: InputDecoration(
                                                labelText: e.value.label))
                                        : DropdownButtonFormField<String>(
                                            initialValue: values[e.key],
                                            decoration: InputDecoration(
                                                labelText: e.value.label),
                                            items: [
                                              for (final o in e.value.options!)
                                                DropdownMenuItem(
                                                    value: o,
                                                    child: Text(o,
                                                        overflow: TextOverflow
                                                            .ellipsis))
                                            ],
                                            onChanged: (v) => update(() {
                                                  values[e.key] = v ?? '';
                                                  if (e.key == 'factor' &&
                                                      v != null) {
                                                    final f = factorFor(v);
                                                    if (f != null)
                                                      controllers['unit']
                                                              ?.text =
                                                          f['unit'].toString();
                                                  }
                                                })))
                            ]))),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Cancel')),
                      FilledButton(
                          onPressed: () {
                            for (final e in controllers.entries) {
                              values[e.key] = e.value.text.trim();
                            }
                            if (fields.entries.any((e) =>
                                !e.value.optional &&
                                (values[e.key] ?? '').isEmpty)) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                      content: Text(
                                          'Complete the required fields.')));
                              return;
                            }
                            if (values.containsKey('factor')) {
                              final f = factorFor(values['factor']!);
                              if (f != null && values['unit'] != f['unit']) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                        content: Text(
                                            'Convert the quantity to the selected factor unit first.')));
                                return;
                              }
                            }
                            Navigator.pop(context, values);
                          },
                          child: Text(submit))
                    ])));
    // Controllers remain valid through the dialog's closing animation.
    if (result != null) return result;
    return null;
  }

  Future<void> login() async {
    final email = TextEditingController(), password = TextEditingController();
    if (!mounted) return;
    await run(() async {
      final r = await api.call('auth/login',
          method: 'POST',
          data: {'email': email.text.trim(), 'password': password.text});
      api.token = r['token'];
      setState(() => user = Map<String, dynamic>.from(r['user']));
      try {
        await refresh();
      } catch (e) {
        notice(e);
      }
    });
    email.dispose();
    password.dispose();
  }

  final emailController = TextEditingController(),
      passController = TextEditingController();
  Future<void> signIn() async {
    await run(() async {
      final r = await api.call('auth/login', method: 'POST', data: {
        'email': emailController.text.trim(),
        'password': passController.text
      });
      api.token = r['token'];
      J profile;
      try {
        profile = Map<String, dynamic>.from(await api.call('me'));
      } catch (_) {
        api.token = null;
        rethrow;
      }
      setState(() {
        user = Map<String, dynamic>.from(profile);
        page = 'Overview';
      });
      passController.clear();
      await refresh();
    });
  }

  @override
  void dispose() {
    emailController.dispose();
    passController.dispose();
    super.dispose();
  }

  Widget brand() => Row(children: [
        Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
                color: lime, borderRadius: BorderRadius.circular(13)),
            child: const Icon(Icons.blur_on, color: forest, size: 30)),
        const SizedBox(width: 12),
        const Text('CarbonIQ',
            style: TextStyle(
                fontSize: 25,
                fontWeight: FontWeight.w800,
                letterSpacing: -1.2,
                color: paper))
      ]);
  Widget signInView() => Scaffold(
      body: Center(
          child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                            padding: const EdgeInsets.all(28),
                            decoration: BoxDecoration(
                                color: forest,
                                borderRadius: BorderRadius.circular(24)),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  brand(),
                                  const SizedBox(height: 28),
                                  const Text('Industrial carbon intelligence',
                                      style: TextStyle(
                                          color: paper,
                                          fontSize: 30,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: -1)),
                                  const SizedBox(height: 8),
                                  const Text(
                                      'Factory emissions, reduction planning and evidence reporting.',
                                      style: TextStyle(
                                          color: Color(0xffb8d2c6),
                                          height: 1.5))
                                ])),
                        const SizedBox(height: 24),
                        TextField(
                            controller: emailController,
                            decoration:
                                const InputDecoration(labelText: 'Work email')),
                        const SizedBox(height: 12),
                        TextField(
                            controller: passController,
                            obscureText: true,
                            onSubmitted: (_) => signIn(),
                            decoration:
                                const InputDecoration(labelText: 'Password')),
                        const SizedBox(height: 16),
                        FilledButton(
                            onPressed: busy ? null : signIn,
                            child: const Text('Sign in to workspace')),
                        const SizedBox(height: 12),
                        const Text(
                            'Use an account provisioned by your factory administrator.',
                            style: TextStyle(color: soft))
                      ])))));
  Widget card(Widget child) => Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
          color: paper,
          border: Border.all(color: edge),
          borderRadius: BorderRadius.circular(20)),
      child: child);
  Widget title(String text) => Text(text,
      style: const TextStyle(
          fontSize: 21,
          fontWeight: FontWeight.w700,
          letterSpacing: -.7,
          color: ink));
  Widget sub(String text) => Text(text,
      style: const TextStyle(fontSize: 13, color: soft, height: 1.45));
  Widget action(String name, IconData icon, VoidCallback fn) =>
      FilledButton.icon(
          onPressed: busy ? null : fn,
          icon: Icon(icon, size: 18),
          label: Text(name));
  Widget sidebar() => Container(
      width: 236,
      color: forest,
      padding: const EdgeInsets.fromLTRB(16, 26, 16, 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(left: 8), child: brand()),
        const SizedBox(height: 40),
        const Padding(
            padding: EdgeInsets.only(left: 12),
            child: Text('WORKSPACE',
                style: TextStyle(
                    color: Color(0xffa4c3b7),
                    fontSize: 10,
                    letterSpacing: 2,
                    fontWeight: FontWeight.bold))),
        const SizedBox(height: 14),
        for (final p in navigation)
          Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => open(p),
                  child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 13),
                      decoration: BoxDecoration(
                          color: page == p
                              ? const Color(0xff29564a)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(12)),
                      child: Row(children: [
                        Icon(navIcon(p),
                            size: 20,
                            color: page == p ? lime : const Color(0xffb5d0c4)),
                        const SizedBox(width: 12),
                        Expanded(
                            child: Text(p,
                                style: TextStyle(
                                    color: page == p ? lime : paper,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 14)))
                      ])))),
        const Spacer(),
        const Divider(color: Color(0xff416458)),
        ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(
                backgroundColor: lime,
                child: Icon(Icons.person, color: forest)),
            title: Text(role.toUpperCase(),
                style: const TextStyle(
                    color: paper, fontSize: 12, fontWeight: FontWeight.bold)),
            subtitle: Text(user?['email'] ?? '',
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(color: Color(0xffb5d0c4), fontSize: 11))),
        TextButton.icon(
            onPressed: logout,
            icon: const Icon(Icons.logout, color: lime, size: 17),
            label: const Text('Sign out', style: TextStyle(color: lime)))
      ]));
  IconData navIcon(String p) => switch (p) {
        'Overview' => Icons.dashboard_outlined,
        'Activity data' => Icons.table_rows_outlined,
        'AI intelligence' => Icons.auto_awesome_outlined,
        'Reduction projects' => Icons.savings_outlined,
        'MRV reports' => Icons.description_outlined,
        'Carbon credits' => Icons.verified_outlined,
        _ => Icons.admin_panel_settings_outlined
      };
  void logout() {
    if (api.token != null) {
      api.call('auth/logout', method: 'POST').catchError((Object _) => null);
    }
    clearSession();
  }

  void clearSession() => setState(() {
        api.token = null;
        user = null;
        rows = [];
        factors = [];
        projects = [];
        reports = [];
        credits = [];
        recommendations = [];
        optimization = {};
        creditResult = null;
        filteredSummary = null;
        periodFilter = 'All periods';
        documents.clear();
        summary = {};
        ml = {};
        page = 'Overview';
      });
  void open(String p) {
    setState(() => page = p);
    if (p == 'AI intelligence') run(loadMl);
  }

  Future<void> loadMl() async {
    final m = await api.call('intelligence');
    final rec = await api.call('recommendations');
    if (mounted)
      setState(() {
        ml = Map<String, dynamic>.from(m);
        recommendations = list(rec);
      });
  }

  Widget metric(String label, String value, String detail, IconData icon) =>
      card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: jade, size: 22),
        const SizedBox(height: 14),
        sub(label),
        Text(value,
            style: const TextStyle(
                fontSize: 29,
                fontWeight: FontWeight.w800,
                letterSpacing: -1.2,
                color: ink)),
        sub(detail)
      ]));
  Widget hero() => Container(
      padding: const EdgeInsets.all(25),
      decoration: BoxDecoration(
          gradient: const LinearGradient(
              colors: [Color(0xff1b5145), forest, Color(0xff102e2c)]),
          borderRadius: BorderRadius.circular(24)),
      child: Stack(children: [
        Positioned.fill(
            child: IgnorePointer(child: CustomPaint(painter: Contour()))),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('●  INDUSTRIAL WORKSPACE',
              style: TextStyle(
                  color: lime,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.8)),
          const SizedBox(height: 14),
          Text(
              role == 'admin'
                  ? 'Factory overview'
                  : role == 'department'
                      ? 'Department overview'
                      : 'Sustainability overview',
              style: const TextStyle(
                  color: paper,
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1.3)),
          const SizedBox(height: 5),
          const Text(
              'Track recorded emissions and plan evidence-backed improvements.',
              style: TextStyle(color: Color(0xffc4dbd1))),
          const SizedBox(height: 16),
          FilledButton.icon(
              style: FilledButton.styleFrom(
                  backgroundColor: lime, foregroundColor: forest),
              onPressed: () => open('Activity data'),
              icon: const Icon(Icons.add),
              label: const Text('Add activity data'))
        ])
      ]));
  Widget chart(String key) {
    final data = Map<String, dynamic>.from(viewSummary[key] ?? {});
    final entries = data.entries.toList()
      ..sort((a, b) => (b.value as num).compareTo(a.value as num));
    final max = entries.isEmpty ? 1.0 : (entries.first.value as num).toDouble();
    return card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      title('Emission breakdown'),
      const SizedBox(height: 10),
      Wrap(spacing: 8, children: [
        for (final k in ['Departments', 'Processes', 'Fuels', 'Scopes'])
          ChoiceChip(
              label: Text(k),
              selected: breakdown == k,
              onSelected: (_) => setState(() => breakdown = k))
      ]),
      const SizedBox(height: 16),
      if (entries.isEmpty) sub('No recorded emissions yet.'),
      for (final e in entries)
        Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Column(children: [
              Row(children: [
                Expanded(child: Text(e.key)),
                Text(fmt(e.value) + ' t',
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, color: jade))
              ]),
              const SizedBox(height: 6),
              ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                      value: max > 0 ? (e.value as num) / max : 0,
                      minHeight: 9,
                      backgroundColor: canvas,
                      color: jade))
            ]))
    ]));
  }

  Widget trend() {
    final months = Map<String, dynamic>.from(viewSummary['months'] ?? {});
    final keys = months.keys.toList()..sort();
    final max = months.values
        .fold<double>(0, (a, b) => (b as num) > a ? b.toDouble() : a);
    return card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      title('Historical emissions'),
      sub('Recorded monthly totals · tCO₂e'),
      const SizedBox(height: 16),
      if (keys.isEmpty)
        sub('Add records to see a trend.')
      else
        SizedBox(
            height: 150,
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              for (final k in keys)
                Expanded(
                    child: Tooltip(
                        message: k + ' · ' + fmt(months[k]) + ' tCO₂e',
                        child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Container(
                                  width: 24,
                                  height: max > 0
                                      ? 110 * (months[k] as num) / max
                                      : 0,
                                  decoration: BoxDecoration(
                                      color: jade,
                                      borderRadius: BorderRadius.circular(5))),
                              const SizedBox(height: 6),
                              if (keys.length <= 8)
                                Text(k.substring(5),
                                    style: const TextStyle(
                                        fontSize: 10, color: soft))
                            ])))
            ]))
    ]));
  }

  Widget overview(bool wide) {
    final key = breakdown.toLowerCase();
    final years = ((summary['months'] as Map?)?.keys ?? []).map((k)=>k.toString().substring(0,4)).toSet().toList()..sort();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      hero(),
      const SizedBox(height: 16),
      Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, children: [
        const Text('Reporting period'),
        DropdownButton<String>(value:periodFilter,items:[
          for(final y in ['All periods',...years]) DropdownMenuItem(value:y,child:Text(y))
        ],onChanged:(y) {
          if(y==null) return;
          run(() async {
            final data=y=='All periods' ? null : await api.call('summary?year=$y');
            if(mounted) setState(() {periodFilter=y;filteredSummary=data==null ? null : Map<String,dynamic>.from(data);});
          });
        })
      ]),
      card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        title(role == 'admin'
            ? 'Inventory governance'
            : role == 'department'
                ? 'Department workspace'
                : 'Reduction oversight'),
        sub(role == 'admin'
            ? 'Review data provenance and factor coverage before publishing reports.'
            : role == 'department'
                ? 'Your access is limited to ' +
                    department +
                    '. Review activity records and local projects.'
                : 'Compare department hotspots, review project assumptions and prepare MRV reports.'),
        const SizedBox(height: 8),
        sub('Record quality · ' + (viewSummary['quality'] ?? {}).toString()),
        TextButton(
            onPressed: () => open(role == 'admin'
                ? 'Administration'
                : role == 'department'
                    ? 'Activity data'
                    : 'MRV reports'),
            child: Text(role == 'admin'
                ? 'Manage workspace'
                : role == 'department'
                    ? 'Review records'
                    : 'Open MRV reports'))
      ])),
      const SizedBox(height: 16),
      if (wide)
        Row(children: [
          Expanded(
              child: metric(
                  'Total emissions',
                  fmt(viewSummary['totalTonnes']) + ' t',
                  'CO₂e · recorded inventory',
                  Icons.co2)),
          const SizedBox(width: 12),
          Expanded(
              child: metric(
                  'Production intensity',
                  fmt(viewSummary['intensityKgPerUnit']),
                  'kg CO₂e per production unit',
                  Icons.speed)),
          const SizedBox(width: 12),
          Expanded(
              child: metric(
                  'Activity records',
                  '${viewSummary['recordCount'] ?? 0}',
                  'Within your access scope',
                  Icons.fact_check_outlined))
        ])
      else
        metric('Total emissions', fmt(viewSummary['totalTonnes']) + ' t',
            'CO₂e · recorded inventory', Icons.co2),
      const SizedBox(height: 16),
      if (wide)
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: chart(key)),
          const SizedBox(width: 14),
          Expanded(child: trend())
        ])
      else ...[chart(key), const SizedBox(height: 12), trend()],
      const SizedBox(height: 16),
      action('Explore AI intelligence', Icons.auto_awesome,
          () => open('AI intelligence'))
    ]);
  }

  Future<void> createProject({J? suggestion}) async {
    final v = await form(
        'Model a reduction scenario',
        {
          'name': Field('Project name',
              initial: suggestion?['title']?.toString() ?? ''),
          'department': Field('Department',
              initial: department.isNotEmpty
                  ? department
                  : (suggestion?['department']?.toString() ?? '')),
          'baselineTonnes': Field('Baseline emissions (tCO₂e)',
              initial: suggestion?['tonnes']?.toString() ?? ''),
          'reductionPercent': const Field('Expected reduction (%)'),
          'cost': const Field('Implementation cost (₹)'),
          'annualSavings': const Field('Annual savings (₹)'),
          'assumptions': const Field('Assumptions, evidence and confidence'),
          'documentIds': const Field('Evidence IDs, comma separated',optional:true)
        },
        submit: 'Save scenario');
    if (v == null) return;
    await run(() async {
      await api.call('projects', method: 'POST', data: {
        ...v,
        'documentIds': (v['documentIds'] as String).split(',').map((x)=>x.trim()).where((x)=>x.isNotEmpty).toList(),
        for (final k in [
          'baselineTonnes',
          'reductionPercent',
          'cost',
          'annualSavings'
        ])
          k: double.parse(v[k] as String)
      });
      await refresh();
      notice('Scenario saved.');
    });
  }

  Future<void> optimise() async {
    if (projects.length > 16) {
      notice('Optimisation supports up to 16 projects.');
      return;
    }
    final v = await form('Optimise project portfolio',
        {'budget': const Field('Available budget (₹)')},
        submit: 'Optimise');
    if (v == null) return;
    await run(() async {
      final result = await api.call('optimise', method: 'POST', data: {
        'budget': double.parse(v['budget'] as String),
        'actions': [
          for (final p in projects)
            {
              'name': p['name'],
              'cost': p['cost'],
              'annualSavings': p['annualSavings'],
              'reductionTonnes': p['reductionTonnes']
            }
        ]
      });
      setState(() => optimization = Map<String, dynamic>.from(result));
    });
  }

  Widget projectPage() =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          title('Reduction portfolio'),
          sub('Compare user-supplied cost and reduction assumptions before implementation.'),
          const SizedBox(height: 12),
          Wrap(spacing: 8, children: [
            action('Create scenario', Icons.add, () => createProject()),
            action('Optimise budget', Icons.tune, optimise)
          ]),
          if (optimization.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('Selected: ' + (optimization['selected'] as List).join(', ')),
            sub('Estimated reduction ' +
                fmt(optimization['reductionTonnes']) +
                ' tCO₂e · Cost ₹' +
                fmt(optimization['cost'], 0)),
            sub(optimization['assumption'].toString())
          ]
        ])),
        const SizedBox(height: 16),
        if (projects.isEmpty) sub('No reduction projects have been recorded.'),
        for (final p in projects)
          Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: card(Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Expanded(child: title(p['name'].toString())),
                      Chip(label: Text(p['status'].toString()))
                    ]),
                    sub(p['department'].toString()),
                    const SizedBox(height: 10),
                    Text('Reduction  ' +
                        fmt(p['reductionTonnes']) +
                        ' tCO₂e  •  Payback ' +
                        fmt(p['paybackMonths']) +
                        ' months'),
                    Text('Cost ₹' +
                        fmt(p['cost'], 0) +
                        '  •  Annual savings ₹' +
                        fmt(p['annualSavings'], 0)),
                    sub('Projected emissions: ' +
                        fmt(p['projectedTonnes']) +
                        ' tCO₂e'),
                    sub('Assumptions: ' + p['assumptions'].toString()),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, children: [
                      TextButton(
                          onPressed: () => run(() async {
                                await api.call('projects/' + p['id'],
                                    method: 'PATCH',
                                    data: {'status': 'implemented'});
                                await refresh();
                              }),
                          child: const Text('Mark implemented')),
                      TextButton(
                          onPressed: () => run(() async {
                                await api.call('projects/' + p['id'],
                                    method: 'PATCH',
                                    data: {'status': 'paused'});
                                await refresh();
                              }),
                          child: const Text('Pause'))
                    ])
                  ])))
      ]);
  Future<void> createReport() async {
    final v = await form(
        'Create MRV report',
        {
          'department': Field('Department', initial: department),
          'baselineStart': const Field('Baseline start YYYY-MM-DD'),
          'baselineEnd': const Field('Baseline end YYYY-MM-DD'),
          'actualStart': const Field('Actual start YYYY-MM-DD'),
          'actualEnd': const Field('Actual end YYYY-MM-DD'),
          'conditionMultiplier':
              const Field('Operating adjustment multiplier', initial: '1'),
          'conditions':
              const Field('Operating conditions and adjustment limitations')
        },
        submit: 'Generate report');
    if (v == null) return;
    await run(() async {
      await api.call('reports', method: 'POST', data: {
        ...v,
        'conditionMultiplier': double.parse(v['conditionMultiplier'] as String)
      });
      await refresh();
      notice('Report generated.');
    });
  }

  Future<void> savePdf(String id) async {
    final bytes = await api.download('reports/' + id + '/pdf');
    await FileSaver.instance.saveFile(
        name: 'CarbonIQ-report-' + id,
        bytes: bytes,
        fileExtension: 'pdf',
        mimeType: MimeType.pdf);
  }

  Widget reportPage() =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          title('Measurement, reporting and verification'),
          sub('Compare chronological periods using production-adjusted baselines. Reports retain factor snapshots and evidence hashes.'),
          const SizedBox(height: 12),
          action('Generate report', Icons.description_outlined, createReport)
        ])),
        const SizedBox(height: 16),
        if (reports.isEmpty)
          sub('No reports generated yet. Production records are required for both periods.'),
        for (final r in reports)
          Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: card(Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    title(r['department'].toString()),
                    sub(r['status'].toString()),
                    Text('Adjusted reduction: ' +
                        fmt((r['comparison'] as Map)['adjustedReductionKg']) +
                        ' kg CO₂e'),
                    sub(r['conditions'].toString()),
                    TextButton.icon(
                        onPressed: () => run(() => savePdf(r['id'].toString())),
                        icon: const Icon(Icons.download),
                        label: const Text('Download PDF'))
                  ])))
      ]);
  J? creditResult;
  Future<void> assess() async {
    if(projects.isEmpty) {notice('Create a reduction project first.');return;}
    final choices={for(final p in projects) '${p['name']} · ${p['id']}':p};
    final v = await form(
        'Assess a project',
        {
          'project': Field('Saved project',options:choices.keys.toList()),
          'type': const Field('Project type',
              options: ['industrial-efficiency', 'landfill-methane', 'other']),
          'nonObligated': const Field('Non-obligated entity?',
              options: ['Unknown', 'Yes', 'No']),
        },
        submit: 'Assess');
    if (v == null) return;
    final project=choices[v['project']]!;
    await run(() async {
      final r = await api.call('credits/assess', method: 'POST', data: {
        ...v,
        'projectId':project['id'],
        'department':project['department'],
        'nonObligated': v['nonObligated'] == 'Yes',
      });
      setState(() => creditResult = Map<String, dynamic>.from(r));
      await refresh();
    });
  }

  Future<void> creditReview(J c) async {
    final v = await form('Record external review', {
      'verificationStatus': const Field('Review status', options: [
        'Not validated',
        'Validation pending',
        'Verification pending',
        'External review completed'
      ]),
      'reference': const Field('External review reference')
    });
    if (v != null)
      await run(() async {
        await api.call('credits/' + c['id'], method: 'PATCH', data: v);
        await refresh();
      });
  }

  Future<void> creditPdf(String id) async {
    final bytes = await api.download('credits/$id/pdf');
    await FileSaver.instance.saveFile(
        name: 'CarbonIQ-credit-' + id,
        bytes: bytes,
        fileExtension: 'pdf',
        mimeType: MimeType.pdf);
  }

  Widget creditPage() =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.verified_outlined, color: jade, size: 28),
          title('Carbon-credit screening'),
          sub('Screen against Indian Carbon Market methodology candidates. Issuance requires formal validation and verification.'),
          const SizedBox(height: 12),
          action('Assess project', Icons.fact_check_outlined, assess),
          if (creditResult != null) ...[
            const Divider(height: 26),
            title(creditResult!['status'].toString()),
            Text('Methodology candidate · ' +
                (creditResult!['methodologyCandidate'] ?? 'None').toString()),
            Text('Estimated reduction · ' +
                fmt(creditResult!['estimatedReductionTonnes']) +
                ' tCO₂e'),
            if (creditResult!['indicativeGrossUnits'] != null) ...[
              Text('Indicative gross units · ' +
                  creditResult!['indicativeGrossUnits'].toString()),
              sub(creditResult!['quantityAssumption'].toString())
            ],
            for (final m in creditResult!['missing'] as List)
              sub('• ' + m.toString()),
            TextButton(
                onPressed: () => showDialog<void>(
                    context: context,
                    builder: (context) => AlertDialog(
                            title: const Text('Official methodology source'),
                            content: SelectableText(
                                creditResult!['source'].toString()),
                            actions: [
                              TextButton(
                                  onPressed: () => Navigator.pop(context),
                                  child: const Text('Close'))
                            ])),
                child: const Text('View source'))
          ]
        ])),
        const SizedBox(height: 16),
        title('Assessment register'),
        for (final c in credits)
          Padding(
              padding: const EdgeInsets.only(top: 10),
              child: card(Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    title(c['project'].toString()),
                    sub(c['status'].toString()),
                    sub(c['verificationStatus'].toString()),
                    Wrap(spacing: 8, children: [
                      TextButton(
                          onPressed: () => creditReview(c),
                          child: const Text('Record review')),
                      TextButton(
                          onPressed: () =>
                              run(() => creditPdf(c['id'].toString())),
                          child: const Text('Download report'))
                    ])
                  ])))
      ]);
  Future<void> createUser() async {
    final v = await form(
        'Provision user',
        {
          'email': const Field('Work email'),
          'password':
              const Field('Temporary password (12+ characters)', obscure: true),
          'role': const Field('Role',
              options: ['department', 'sustainability', 'admin']),
          'department': const Field('Department or All', initial: 'All')
        },
        submit: 'Create user');
    if (v != null)
      await run(() async {
        await api.call('users', method: 'POST', data: v);
        notice('User created.');
      });
  }

  Future<void> createFactor() async {
    final v = await form(
        'Register emission factor',
        {
          'name': const Field('Factor name'),
          'category': const Field('Activity category', options: [
            'fuel',
            'process',
            'transport',
            'refrigerant',
            'waste'
          ]),
          'unit': const Field('Activity unit'),
          'scope': const Field('Scope', options: ['1', '3']),
          'boundary': const Field('Boundary',
              options: ['stationary', 'owned', 'third-party']),
          'co2': const Field('kg CO₂ per unit', initial: '0'),
          'ch4': const Field('kg CH₄ per unit', initial: '0'),
          'n2o': const Field('kg N₂O per unit', initial: '0'),
          'version': const Field('Source version'),
          'source': const Field('Source HTTPS URL'),
          'applicability': const Field('Applicability and limitations'),
          'gwpVersion': const Field('GWP version',
              initial: 'AR5 GWP100 without climate-carbon feedback'),
          'gwpSource': const Field('GWP source HTTPS URL',
              initial:
                  'https://www.ipcc.ch/site/assets/uploads/2018/02/WG1AR5_Chapter08_FINAL.pdf')
        },
        submit: 'Register factor');
    if (v == null) return;
    await run(() async {
      await api.call('factors', method: 'POST', data: {
        ...v,
        'scope': int.parse(v['scope'] as String),
        'gasesPerUnit': {
          'CO2': double.parse(v['co2'] as String),
          'CH4': double.parse(v['ch4'] as String),
          'N2O': double.parse(v['n2o'] as String)
        }
      });
      await refresh();
      notice('Factor registered.');
    });
  }

  Future<void> editFactory() async {
    final v = await form('Factory profile', {
      'name': Field('Factory name', initial: (user?['factory_name'] ?? '').toString()),
      'industry': Field('Industry', initial: (user?['industry'] ?? '').toString())
    });
    if (v == null) return;
    await run(() async {
      await api.call('factory', method: 'PATCH', data: v);
      final profile = await api.call('me');
      if (mounted) setState(() => user = Map<String,dynamic>.from(profile));
      notice('Factory profile updated.');
    });
  }

  Widget adminPage() =>
      card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        title('Workspace administration'),
        sub('Provision role-based users and register versioned emission factors.'),
        const SizedBox(height: 12),
        Wrap(spacing: 8, children: [
          action('Factory profile', Icons.factory_outlined, editFactory),
          action('Add user', Icons.person_add_alt, createUser),
          action('Manage users', Icons.manage_accounts,
              () => showUsers().catchError(notice)),
          action('Add factor', Icons.calculate_outlined, createFactor),
          action(
              'View audit log',
              Icons.history,
              () => run(() async {
                    final log = await api.call('audit');
                    if (mounted)
                      showDialog<void>(
                          context: context,
                          builder: (context) => AlertDialog(
                                  title: const Text('Audit log'),
                                  content: SingleChildScrollView(
                                      child: SelectableText(
                                          const JsonEncoder.withIndent('  ')
                                              .convert(log))),
                                  actions: [
                                    TextButton(
                                        onPressed: () => Navigator.pop(context),
                                        child: const Text('Close'))
                                  ]));
                  }))
        ])
      ]));
  Future<void> showUsers() async {
    final users = list(await api.call('users'));
    if (!mounted) return;
    await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
                title: const Text('User accounts'),
                content: SizedBox(
                    width: 500,
                    child: SingleChildScrollView(
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                      for (final u in users)
                        ListTile(
                            title: Text(u['email'].toString()),
                            subtitle: Text(u['role'].toString()),
                            trailing: Switch(
                                value: u['active'] as bool,
                                onChanged: u['id'] == user?['id']
                                    ? null
                                    : (active) {
                                        Navigator.pop(context);
                                        run(() async {
                                          await api.call('users/' + u['id'],
                                              method: 'PATCH',
                                              data: {'active': active});
                                          notice('Account status updated.');
                                        });
                                      }))
                    ]))),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close'))
                ]));
  }

  Future<void> showDocuments() async {
    final docs = list(await api.call('documents'));
    if (!mounted) return;
    await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
                title: const Text('Evidence register'),
                content: SizedBox(
                    width: 500,
                    child: SingleChildScrollView(
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                      if (docs.isEmpty) sub('No source documents stored.'),
                      for (final d in docs)
                        ListTile(
                            title: Text(d['filename'].toString()),
                            subtitle: SelectableText(d['department'].toString()+' · '+d['id'].toString()),
                            trailing: IconButton(
                                tooltip: 'Download original',
                                icon: const Icon(Icons.download),
                                onPressed: () => run(() async {
                                      final original = await api
                                          .call('documents/' + d['id']);
                                      await FileSaver.instance.saveFile(
                                          name: d['filename'].toString(),
                                          bytes: base64Decode(
                                              original['data'] as String),
                                          includeExtension: false,
                                          mimeType: MimeType.other);
                                    })))
                    ]))),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close'))
                ]));
  }

  Future<void> storeEvidence() async {
    try {
      final picked=await FilePicker.platform.pickFiles(withData:true);
      if(picked==null || !mounted) return;
      final file=picked.files.single, bytes=file.bytes;
      if(bytes==null || bytes.length>8000000) {notice('Choose a file under 8 MB.');return;}
      final v=await form('Store supporting evidence',{'department':Field('Department',initial:department)});
      if(v==null) return;
      await run(() async {
        await api.call('documents',method:'POST',data:{
          'department':v['department'],'filename':file.name,'data':base64Encode(bytes)
        });
        notice('Evidence stored. Copy its ID from the evidence register to link a project.');
      });
    } catch(e) {notice(e);}
  }

  Widget pageBody(bool wide) => switch (page) {
        'Overview' => overview(wide),
        'Activity data' => dataPage(),
        'AI intelligence' => intelligencePage(),
        'Reduction projects' => projectPage(),
        'MRV reports' => reportPage(),
        'Carbon credits' => creditPage(),
        _ => adminPage()
      };
  @override
  Widget build(BuildContext context) {
    if (user == null) return signInView();
    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 1050;
      final content = SingleChildScrollView(
          padding: EdgeInsets.all(wide ? 28 : 16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              if (!wide)
                PopupMenuButton<String>(
                    icon: const Icon(Icons.menu),
                    onSelected: open,
                    itemBuilder: (_) => [
                          for (final p in navigation)
                            PopupMenuItem(value: p, child: Text(p))
                        ]),
              Expanded(
                  child: Text(page,
                      style: const TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1.2))),
              IconButton(
                  tooltip: 'Refresh data',
                  onPressed: busy ? null : () => run(refresh),
                  icon: const Icon(Icons.refresh)),
              if (!wide)
                IconButton(
                    tooltip: 'Sign out',
                    onPressed: logout,
                    icon: const Icon(Icons.logout))
            ]),
            sub((user?['factory_name'] ?? 'Factory workspace').toString() + '  /  ' + role.toUpperCase()),
            if (busy) const LinearProgressIndicator(),
            const SizedBox(height: 22),
            pageBody(wide),
            const SizedBox(height: 24),
            sub('CarbonIQ  •  Industrial inventory workspace')
          ]));
      return Scaffold(
          body: SafeArea(
              child: wide
                  ? Row(children: [sidebar(), Expanded(child: content)])
                  : content));
    });
  }

  final List<J> documents = [];
  String get factorLabelProduction => 'Production record';
  String factorLabel(J f) => "${f['name']} · ${f['unit']} · ${f['id']}";
  String get operationsLabel => 'Operational record';
  List<String> get factorOptions =>
      [factorLabelProduction, operationsLabel, ...factors.map(factorLabel)];
  J? factorFor(String label) {
    for (final f in factors) {
      if (factorLabel(f) == label || f['id'] == label || f['name'] == label)
        return f;
    }
    return null;
  }

  Future<J?> activityForm({J? seed, String? docId}) async {
    final s = seed ?? {};
    final selected =
        factorFor((s['factorid'] ?? s['factorId'] ?? '') as String);
    final values = await form(
        'Review industrial activity',
        {
          'factor': Field('Emission factor or production record',
              initial: selected == null
                  ? factorLabelProduction
                  : factorLabel(selected),
              options: factorOptions),
          'department': Field('Department',
              initial: department.isNotEmpty
                  ? department
                  : (s['department'] ?? '').toString()),
          'process': Field('Process', initial: (s['process'] ?? '').toString()),
          'activity':
              Field('Activity name', initial: (s['activity'] ?? '').toString()),
          'quantity': Field('Activity quantity',
              initial: (s['quantity'] ?? '').toString()),
          'unit': Field('Unit for production or operations',
              initial: (s['unit'] ?? selected?['unit'] ?? 'unit').toString()),
          'period': Field('Record date YYYY-MM-DD',
              initial: (s['period'] ?? today).toString()),
          'quality': Field('Data quality',
              initial: (s['quality'] ?? 'recorded').toString(),
              options: ['recorded', 'measured', 'estimated']),
          'assumptions': Field('Assumptions or conversion source',
              initial: (s['assumptions'] ?? 'Existing operational record')
                  .toString()),
          'vehicleType': Field('Vehicle type · optional',
              optional: true, initial: (s['vehicletype'] ?? '').toString()),
          'distanceKm': Field('Distance km · optional',
              optional: true, initial: (s['distancekm'] ?? '').toString()),
          'loadTonnes': Field('Load tonnes · optional',
              optional: true, initial: (s['loadtonnes'] ?? '').toString()),
          'operatingHours': Field('Operating hours · optional',
              optional: true, initial: (s['operatinghours'] ?? '').toString()),
          'material': Field('Raw material / waste treatment · optional',
              optional: true, initial: (s['material'] ?? '').toString()),
          'maintenance': Field('Maintenance reference · optional',
              optional: true, initial: (s['maintenance'] ?? '').toString())
        },
        submit: 'Review record');
    if (values == null) return null;
    final f = factorFor(values['factor']);
    if (f == null &&
        ![factorLabelProduction, operationsLabel].contains(values['factor']))
      throw Exception('Select a valid factor.');
    final q = double.tryParse(values['quantity'] as String);
    if (q == null || !q.isFinite || q <= 0)
      throw Exception('Quantity must be positive.');
    final ids = docId != null ? [docId] : <String>[];
    final attributes = {
      for (final key in [
        'vehicleType',
        'distanceKm',
        'loadTonnes',
        'operatingHours',
        'material',
        'maintenance'
      ])
        if ((values[key] as String).isNotEmpty) key: values[key]
    };
    return {
      'category': f?['category'] ??
          (values['factor'] == operationsLabel ? 'operations' : 'production'),
      'factorId': f?['id'],
      'department': values['department'],
      'process': values['process'],
      'activity': values['activity'],
      'quantity': q,
      'unit': f?['unit'] ?? values['unit'],
      'period': values['period'],
      'quality': values['quality'],
      'assumptions': values['assumptions'],
      'documentIds': ids,
      'attributes': attributes
    };
  }

  Future<void> manual() async {
    final r = await activityForm();
    if (r == null) return;
    await run(() async {
      await api.call('activities', method: 'POST', data: r);
      await refresh();
      notice('Activity saved.');
    });
  }

  Future<void> upload(bool sheet) async {
    final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        withData: true,
        allowedExtensions:
            sheet ? ['csv', 'xlsx'] : ['pdf', 'png', 'jpg', 'jpeg', 'txt']);
    if (picked == null || !mounted) return;
    final file = picked.files.single, bytes = file.bytes;
    if (bytes == null || bytes.length > 8000000) {
      notice('Choose a file under 8 MB.');
      return;
    }
    final dep = await form('Import destination',
        {'department': Field('Department', initial: department)},
        submit: 'Continue');
    if (dep == null) return;
    String? documentId;
    await run(() async {
      final d = await api.call('documents', method: 'POST', data: {
        'department': dep['department'],
        'filename': file.name,
        'data': base64Encode(bytes)
      });
      documentId = d['id'] as String;
      documents.add({
        'id': documentId,
        'name': file.name,
        'department': dep['department']
      });
    });
    if (documentId == null || !mounted) return;
    J? result;
    await run(() async {
      result = Map<String, dynamic>.from(await api.call('imports/preview',
          method: 'POST',
          data: {'filename': file.name, 'data': base64Encode(bytes)}));
    });
    if (result == null || !mounted) return;
    if (!sheet) {
      final text = result!['text']?.toString() ?? '';
      await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
                  title: const Text('Extracted document text'),
                  content: SingleChildScrollView(child: SelectableText(text)),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Review activity'))
                  ]));
      if (!mounted) return;
      final r = await activityForm(seed: {
        ...Map<String, dynamic>.from(result!['suggestions'] ?? {}),
        'department': dep['department']
      }, docId: documentId);
      if (r != null)
        await run(() async {
          await api.call('activities', method: 'POST', data: r);
          await refresh();
          notice('Document-backed activity saved.');
        });
      return;
    }
    final imported = list(result!['rows']);
    final reviewed = <J>[];
    for (final seed in imported) {
      if (!mounted) return;
      final r = await activityForm(
          seed: {...seed, 'department': dep['department']}, docId: documentId);
      if (r == null) {
        notice('Import cancelled. Original file remains in evidence storage.');
        return;
      }
      reviewed.add(r);
    }
    if (!mounted || reviewed.isEmpty) return;
    final confirm = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
                title: const Text('Confirm spreadsheet import'),
                content: Text('Save ${reviewed.length} reviewed records?'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Import'))
                ]));
    if (confirm == true)
      await run(() async {
        await api
            .call('imports/commit', method: 'POST', data: {'rows': reviewed});
        await refresh();
        notice('Spreadsheet imported.');
      });
  }

  Future<void> loadMore() async {
    final next=list(await api.call('activities?limit=200&offset=${rows.length}'));
    if(mounted) setState((){rows.addAll(next);hasMore=next.length==200;});
    if(next.isEmpty) notice('End of activity register.');
  }

  Widget dataPage() =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          title('Industrial data ingestion'),
          sub('Use existing operational records. Assign a sourced factor and data quality to every activity.'),
          const SizedBox(height: 16),
          Wrap(spacing: 10, runSpacing: 10, children: [
            action('Manual entry', Icons.edit_outlined, manual),
            action('PDF / document', Icons.document_scanner_outlined,
                () => upload(false)),
            action(
                'CSV / Excel', Icons.table_chart_outlined, () => upload(true)),
            OutlinedButton.icon(
                onPressed: storeEvidence,
                icon: const Icon(Icons.upload_file),
                label: const Text('Store evidence')),
            OutlinedButton.icon(
                onPressed: () => showDocuments().catchError(notice),
                icon: const Icon(Icons.folder_open),
                label: const Text('Evidence register'))
          ])
        ])),
        const SizedBox(height: 16),
        title('Activity register'),
        if (rows.isEmpty)
          sub('No activities recorded. Add a record or import a file.'),
        for (final r in rows)
          Padding(
              padding: const EdgeInsets.only(top: 10),
              child: card(Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
          children: [
                    Row(children: [
                      Expanded(
                          child:
                              title(r['activity']?.toString() ?? 'Activity')),
                      Chip(label: Text(r['quality'].toString()))
                    ]),
                    sub('${r['department']} / ${r['process']} · ${r['period']}'),
                    Text(
                        '${r['quantity']} ${r['unit']}  •  ${fmt(r['co2eKg'])} kg CO₂e'),
                    if (r['factor'] != null)
                      SelectableText(
                          'Factor: ${r['factor']['version']} · ${r['factor']['source']}',
                          style: const TextStyle(fontSize: 12, color: soft)),
                    if (r['factor'] != null)
                      ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: const Text('Calculation details'),
                          children: [
                            SelectableText(
                                const JsonEncoder.withIndent('  ').convert({
                              'quantity': r['quantity'],
                              'unit': r['unit'],
                              'gasesPerUnit': r['factor']['gasesPerUnit'],
                              'gwpVersion': r['factor']['gwpVersion'],
                              'gwpSource': r['factor']['gwpSource'],
                              'customGwp': r['factor']['gwpValues'],
                              'co2Kg': r['co2Kg'],
                              'co2eKg': r['co2eKg'],
                              'formula': r['formula'],
                              'applicability': r['factor']['applicability']
                            }))
                          ]),
                    if (r['attributes'] is Map &&
                        (r['attributes'] as Map).isNotEmpty)
                      sub('Operational details · ' +
                          r['attributes'].toString()),
                    if (r['assumptions'] != null)
                      sub(r['assumptions'].toString())
                  ]))),
        if(hasMore)
          TextButton(onPressed:()=>run(loadMore),child:const Text('Load more records'))
      ]);
  Widget intelligencePage() {
    final anomalies = ml['anomalyIndexes'] as List? ?? [];
    final months = ml['months'] as List? ?? [];
    final forecast = ml['forecast'] as List? ?? [];
    final deps = Map<String, dynamic>.from(summary['departments'] ?? {});
    final ranked = deps.entries.toList()
      ..sort((a, b) => (b.value as num).compareTo(a.value as num));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(Icons.auto_awesome, color: jade, size: 28),
        title('Industrial intelligence'),
        sub('Forecasts require at least eight contiguous monthly records. Anomalies require investigation.'),
        const SizedBox(height: 12),
        action('Refresh model analysis', Icons.refresh, () => run(loadMl)),
        const SizedBox(height: 12),
        Text('Model status · ${ml['status'] ?? 'Not loaded'}'),
        if (ml['reason'] != null) sub(ml['reason'].toString()),
        if (forecast.isNotEmpty) ...[
          const SizedBox(height: 12),
          sub('Forecast · next three months, tCO₂e'),
          forecastBars(forecast),
          Text('Next 3 months · ' +
              forecast.map((v) => fmt(v) + ' tCO₂e').join(' / '))
        ],
        if (ml['fuelForecasts'] is Map)
          for (final e in (ml['fuelForecasts'] as Map).entries)
            if (e.value is Map && e.value['forecast'] is List)
              sub('Fuel forecast · ' +
                  e.key.toString() +
                  ' · ' +
                  (e.value['forecast'] as List).map((v) => fmt(v)).join(' / ')),
        if (ml['holdoutMAE'] != null)
          sub('Holdout mean absolute error: ${fmt(ml['holdoutMAE'])} tCO₂e'),
        if (ml['intensity'] is Map) ...[
          if (ml['intensity']['status'] != null)
            sub(ml['intensity']['status'].toString()),
          if (ml['intensity']['anomalyIndexes'] is List)
            sub('Production-intensity review · ' +
              (ml['intensity']['anomalyIndexes'] as List).where((i)=>i is int && i<months.length)
                .map((i)=>months[i as int].toString()).join(', ') +
              ' · unit: ' + ml['intensity']['unit'].toString())
        ],
        if (anomalies.isNotEmpty)
          sub('Investigate months: ' +
              anomalies
                  .where((i) => i is int && i < months.length)
                  .map((i) => months[i].toString())
                  .join(', '))
      ])),
      const SizedBox(height: 16),
      title('Department hotspots'),
      for (final e in ranked)
        Padding(
            padding: const EdgeInsets.only(top: 10),
            child: card(
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              title(e.key),
              Text('${fmt(e.value)} tCO₂e'),
              sub('Review fuel mix, output and operating hours before attributing a cause.'),
              TextButton(
                  onPressed: () => open('Reduction projects'),
                  child: const Text('Model an improvement'))
            ]))),
      if (ranked.isEmpty)
        sub('No emissions data available for hotspot analysis.'),
      const SizedBox(height: 16),
      title('Reduction opportunities'),
      for (final r in recommendations)
        Padding(
            padding: const EdgeInsets.only(top: 10),
            child: card(
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              title(r['title'].toString()),
              sub('${r['department']} · ${fmt(r['tonnes'])} tCO₂e'),
              Text(r['investigation'].toString()),
              if((r['reviewMonths'] as List? ?? []).isNotEmpty)
                sub('Investigate alongside flagged months · '+(r['reviewMonths'] as List).join(', ')),
              sub('Confidence: screening only. ' + r['assumptions'].toString()),
              TextButton(
                  onPressed: () => createProject(suggestion: r),
                  child: const Text('Estimate a project'))
            ])))
    ]);
  }

  Widget forecastBars(List<dynamic> values) {
    final max = values.fold<double>(
        0, (a, v) => (v as num).toDouble() > a ? v.toDouble() : a);
    return SizedBox(
        height: 130,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (int i = 0; i < values.length; i++)
            Expanded(
                child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Text(fmt(values[i]),
                              style:
                                  const TextStyle(fontSize: 12, color: soft)),
                          Container(
                              height:
                                  max > 0 ? 85 * (values[i] as num) / max : 0,
                              decoration: BoxDecoration(
                                  color: const Color(0xff72ad91),
                                  borderRadius: BorderRadius.circular(6))),
                          Text('Month ' + (i + 1).toString(),
                              style: const TextStyle(fontSize: 11, color: soft))
                        ])))
        ]));
  }
}

class Contour extends CustomPainter {
  const Contour();
  @override
  void paint(Canvas c, Size s) {
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0x4488cbb1);
    c.save();
    c.clipRect(Offset.zero & s);
    for (int i = 0; i < 15; i++) {
      c.drawOval(
          Rect.fromCenter(
              center: Offset(s.width * .92, s.height * .5),
              width: 45.0 + i * 17,
              height: 75.0 + i * 15),
          p);
    }
    c.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
