import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:shelf/shelf.dart';
import 'package:http/http.dart' as http;
import 'package:pdf/widgets.dart' as pw;
import 'package:excel/excel.dart';
import 'package:postgres/postgres.dart';
import 'engine.dart';
import 'store.dart';
import 'auth.dart';
import 'csv.dart';

class CarbonApi {
  final Store store;
  final Auth auth;
  final String? mlUrl, mlSecret;
  final _modelCache=<String,({DateTime at,Json data})>{};
  CarbonApi(this.store, this.auth, {this.mlUrl, this.mlSecret});
  Json documentHints(String text) {
    final date = RegExp(r'\b\d{4}-\d{2}-\d{2}\b').firstMatch(text)?.group(0);
    final fuel = RegExp(r'\b(diesel|petrol|natural gas|lpg|bituminous coal)\b',
            caseSensitive: false)
        .firstMatch(text)
        ?.group(0)
        ?.toLowerCase();
    final gj = RegExp(r'([0-9]+(?:\.[0-9]+)?)\s*GJ\b', caseSensitive: false)
        .firstMatch(text)
        ?.group(1);
    final key = {
          'natural gas': 'natural-gas',
          'bituminous coal': 'coal-bituminous'
        }[fuel] ??
        fuel;
    return {
      'text': text,
      'suggestions': {
        if (date != null) 'period': date,
        if (key != null && gj != null) ...{
          'factorId': 'ipcc-2006-$key',
          'quantity': gj,
          'unit': 'GJ',
          'activity': key
        }
      },
      'notice':
          'Confirm extracted values and factor applicability. Convert other units using documented site data.'
    };
  }

  Response json(Object data, [int status = 200]) => Response(status,
          body: jsonEncode(data,
              toEncodable: (v) =>
                  v is DateTime ? v.toUtc().toIso8601String() : v.toString()),
          headers: {
            'content-type': 'application/json',
            'cache-control': 'no-store'
          });
  Future<Json> body(Request r) async {
    final b = BytesBuilder();
    await for (final chunk in r.read()) {
      b.add(chunk);
      if (b.length > 12000000) throw FormatException('Request exceeds 12 MB');
    }
    if (b.length == 0) return {};
    final parsed = jsonDecode(utf8.decode(b.takeBytes()));
    if (parsed is! Map) throw FormatException('Expected JSON object');
    return Map<String, dynamic>.from(parsed);
  }

  void dept(Json u, String department) {
    if (u['role'] == 'department' && u['department'] != department)
      throw const Forbidden();
  }

  Future<void> insertActivity(Json u, Json input,
      {TxSession? transaction}) async {
    final department = requiredText(input['department'], 'department');
    dept(u, department);
    Json row;
    if (input['category'] == 'production' ||
        input['category'] == 'operations') {
      final period = requiredText(input['period'], 'period');
      if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(period) ||
          DateTime.tryParse(period) == null)
        throw FormatException('Invalid period');
      if (!['measured', 'recorded', 'estimated'].contains(input['quality']))
        throw FormatException('Invalid quality');
      row = {
        'category': input['category'],
        'activity': requiredText(input['activity'], 'activity'),
        'department': department,
        'process': requiredText(input['process'], 'process'),
        'period': period,
        'quantity': number(input['quantity'], 'quantity', positive: true),
        'unit': requiredText(input['unit'], 'unit'),
        'quality': input['quality'],
        'scope': null,
        'co2Kg': 0,
        'co2eKg': 0,
        'co2eTonnes': 0,
        'documentIds': input['documentIds'] ?? [],
        'assumptions': input['assumptions'] ?? '',
        'attributes': input['attributes'] is Map ? input['attributes'] : {}
      };
    } else {
      final f = await store.factor(
          u, requiredText(input['factorId'], 'factorId'),
          transaction: transaction);
      row = calculate(input, f);
    }
    for (final id in (row['documentIds'] as List)) {
      const sql =
          'SELECT department FROM documents WHERE id=@id AND factory_id=@f';
      final params = {'id': id, 'f': u['factory_id']};
      final docs = transaction == null
          ? await store.rows(sql, params)
          : (await transaction.execute(Sql.named(sql), parameters: params))
              .map((r) => r.toColumnMap())
              .toList();
      if (docs.isEmpty || docs.first['department'] != department)
        throw FormatException('Document not found in department');
    }
    final id = newId();
    Future<void> persist(TxSession tx) async {
      await tx.execute(
          Sql.named(
              'INSERT INTO activities(id,factory_id,department,period,payload) VALUES (@id,@f,@d,CAST(@p AS date),CAST(@j AS jsonb))'),
          parameters: {
            'id': id,
            'f': u['factory_id'],
            'd': department,
            'p': row['period'],
            'j': jsonEncode(row)
          });
      await tx.execute(
          Sql.named(
              'INSERT INTO audit(id,factory_id,actor,action,resource,detail) VALUES (@id,@f,@u,@a,@r,CAST(@j AS jsonb))'),
          parameters: {
            'id': newId(),
            'f': u['factory_id'],
            'u': u['id'],
            'a': 'activity.create',
            'r': id,
            'j': jsonEncode({'factorId': input['factorId']})
          });
    }

    if (transaction != null) {
      await persist(transaction);
    } else {
      await store.pool.runTx(persist);
    }
  }

  Future<Json> ml(List<Json> rows) async {
    if (mlUrl == null || mlSecret == null || mlSecret!.length < 32)
      return {'status': 'unavailable', 'reason': 'Configure the ML service.'};
    final cacheKey=digest(utf8.encode(rows.map((r)=>r['id'].toString()).join(',')));
    final cached=_modelCache[cacheKey];
    if(cached!=null && DateTime.now().difference(cached.at).inSeconds<30) return cached.data;
    final monthly = <String, Map<String, double>>{};
    final fuelsByMonth=<String,Map<String,double>>{};
    final unitsByMonth=<String,Set<String>>{};
    final emissionMonths = rows
        .where((r) => !['production', 'operations'].contains(r['category']))
        .map((r) => (r['period'] as String).substring(0, 7))
        .toSet();
    for (final r in rows) {
      final month = (r['period'] as String).substring(0, 7);
      if (!emissionMonths.contains(month) || r['category'] == 'operations')
        continue;
      final m =
          monthly.putIfAbsent(month, () => {'emissions': 0, 'production': 0});
      if (r['category'] == 'production') {
        m['production'] = m['production']! + (r['quantity'] as num).toDouble();
        unitsByMonth.putIfAbsent(month,()=> <String>{}).add(r['unit'] as String);
      } else {
        m['emissions'] = m['emissions']! + (r['co2eTonnes'] as num).toDouble();
        if(r['category']=='fuel') {
          final fuels=fuelsByMonth.putIfAbsent(month,()=> <String,double>{});
          final key='${r['activity']} | ${r['unit']}';
          fuels[key]=(fuels[key] ?? 0)+(r['quantity'] as num).toDouble();
        }
      }
    }
    try {
      final res = await http
          .post(Uri.parse('$mlUrl/analyse'),
              headers: {
                'content-type': 'application/json',
                'authorization': 'Bearer $mlSecret'
              },
              body: jsonEncode({
                'months': [
                  for (final e in monthly.entries)
                    {
                      'month': e.key,
                      ...e.value,
                      'productionUnit': unitsByMonth[e.key]?.length==1 ? unitsByMonth[e.key]!.first : null,
                      'fuels': fuelsByMonth[e.key] ?? {}
                    }
                ]
              }))
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) throw Exception();
      final data=Map<String, dynamic>.from(jsonDecode(res.body) as Map);
      if(_modelCache.length>=64) _modelCache.remove(_modelCache.keys.first);
      _modelCache[cacheKey]=(at:DateTime.now(),data:data);
      return data;
    } catch (_) {
      return {
        'status': 'unavailable',
        'reason': 'ML service could not be reached.'
      };
    }
  }

  Future<Response> handle(Request req) async {
    final origin = req.headers['origin'];
    final allowed = (Platform.environment['ALLOWED_ORIGINS'] ??
            'http://localhost:8081,http://127.0.0.1:8081')
        .split(',');
    final cors = <String, String>{
      if (origin != null && allowed.contains(origin))
        'access-control-allow-origin': origin,
      'access-control-allow-headers': 'authorization,content-type',
      'access-control-allow-methods': 'GET,POST,PATCH,OPTIONS',
      'vary': 'Origin'
    };
    Response result;
    try {
      result = await dispatch(req);
    } on Forbidden {
      result = json({'error': 'Forbidden'}, 403);
    } on InvalidLogin {
      result = json({'error': 'Invalid email or password'}, 401);
    } on LoginLimited {
      result = json({'error': 'Too many sign-in attempts. Try again in 15 minutes.'}, 429);
    } on FormatException catch (e) {
      result = json({'error': e.message}, 400);
    } catch (e, st) {
      stderr.writeln('API error: $e\n$st');
      result = json({'error': 'Internal error'}, 500);
    }
    return result.change(headers: cors);
  }

  Future<Response> dispatch(Request req) async {
    final path = req.url.path, method = req.method;
    if (method == 'OPTIONS') return Response(204);
    if (path == 'health' && method == 'GET')
      return json({'status': 'ok', 'name': 'CarbonIQ'});
    if (path == 'auth/login' && method == 'POST')
      return json(await auth.login(await body(req)));
    final u = await auth.authenticate(req.headers['authorization']);
    if (u == null) return json({'error': 'Authentication required'}, 401);
    if (path == 'auth/logout' && method == 'POST') {
      await auth.logout(req.headers['authorization']!);
      return json({'signedOut': true});
    }
    final f = u['factory_id'];
    if (path == 'me' && method == 'GET') return json(u);
    if (path == 'factory' && method == 'PATCH') {
      if (u['role'] != 'admin') throw const Forbidden();
      final b = await body(req), name = requiredText(b['name'], 'factory name'),
          industry = requiredText(b['industry'], 'industry');
      await store.query('UPDATE factories SET name=@n,industry=@i WHERE id=@f', {'n':name,'i':industry,'f':f});
      await store.audit(u, 'factory.update', f as String, {'name':name,'industry':industry});
      return json({'saved':true});
    }
    if (path == 'users' && method == 'POST') {
      if (u['role'] != 'admin') throw const Forbidden();
      final b = await body(req), role = b['role'];
      if (!['admin', 'sustainability', 'department'].contains(role))
        throw FormatException('Invalid role');
      final pw = b['password']?.toString() ?? '';
      if (pw.length < 12 || pw.length > 1024)
        throw FormatException('Use a password of 12 to 1024 characters');
      final department = role == 'department'
          ? requiredText(b['department'], 'department')
          : null;
      final id = newId();
      await store.query(
          'INSERT INTO users(id,factory_id,email,password_hash,role,department) VALUES (@id,@f,@e,@p,@r,@d)',
          {
            'id': id,
            'f': f,
            'e': requiredText(b['email'], 'email').toLowerCase(),
          'p': await hashPasswordAsync(pw),
            'r': role,
            'd': department
          });
      await store.audit(u, 'user.create', id, {'role': role});
      return json({'id': id}, 201);
    }
    if (path == 'users' && method == 'GET') {
      if (u['role'] != 'admin') throw const Forbidden();
      return json(await store.rows(
          'SELECT id,email,role,department,active FROM users WHERE factory_id=@f ORDER BY email',
          {'f': f}));
    }
    if (path.startsWith('users/') && method == 'PATCH') {
      if (u['role'] != 'admin') throw const Forbidden();
      final id = path.substring(6), b = await body(req);
      if (id == u['id'] || b['active'] is! bool)
        throw FormatException(
            'Cannot change your own account or invalid active flag.');
      await store.query(
          'UPDATE users SET active=@a WHERE id=@id AND factory_id=@f',
          {'a': b['active'], 'id': id, 'f': f});
      await store.audit(u, 'user.status', id, {'active': b['active']});
      return json({'saved': true});
    }
    if (path == 'factors' && method == 'GET') {
      final rs = await store.rows(
          'SELECT definition FROM factors WHERE factory_id IS NULL OR factory_id=@f ORDER BY id',
          {'f': f});
      return json([for (final r in rs) r['definition']]);
    }
    if (path == 'factors' && method == 'POST') {
      if (u['role'] != 'admin') throw const Forbidden();
      final factor = validateFactor(await body(req));
      await store.query(
          'INSERT INTO factors(id,factory_id,definition) VALUES (@id,@f,CAST(@j AS jsonb))',
          {'id': factor['id'], 'f': f, 'j': jsonEncode(factor)});
      await store.audit(
          u, 'factor.create', factor['id'], {'version': factor['version']});
      return json(factor, 201);
    }
    if (path == 'activities' && method == 'GET') {
      final q=req.url.queryParameters;
      final limit=int.tryParse(q['limit'] ?? '200') ?? 0;
      final offset=int.tryParse(q['offset'] ?? '0') ?? -1;
      if(limit<1 || limit>500 || offset<0) throw FormatException('Invalid pagination');
      return json(await store.activityPage(u,limit,offset));
    }
    if (path == 'activities' && method == 'POST') {
      await insertActivity(u, await body(req));
      return json({'saved': true}, 201);
    }
    if (path == 'summary' && method == 'GET') {
      final year = req.url.queryParameters['year'];
      if (year != null && !RegExp(r'^\d{4}$').hasMatch(year)) throw FormatException('Use a four-digit year');
      return json(await store.summary(u,year));
    }
    if (path == 'intelligence' && method == 'GET')
      return json(await ml(await store.activities(u)));
    if (path == 'recommendations' && method == 'GET') {
      final history=await store.activities(u);
      final model=await ml(history);
      final months=model['months'] as List? ?? [];
      final flags=model['anomalyIndexes'] as List? ?? [];
      final flaggedMonths={for(final i in flags) if(i is int && i>=0 && i<months.length) months[i].toString()};
      final rows = history
          .where((r) => !['production', 'operations'].contains(r['category']))
          .toList();
      final groups = <String, Json>{};
      for (final r in rows) {
        final key = '${r['department']} | ${r['category']}';
        final g = groups.putIfAbsent(
            key,
            () => {
                  'department': r['department'],
                  'category': r['category'],
                  'tonnes': 0.0
                });
        g['tonnes'] = (g['tonnes'] as num).toDouble() +
            (r['co2eTonnes'] as num).toDouble();
      }
      const guidance = {
        'fuel': [
          'Review boiler and furnace efficiency',
          'Compare fuel use against output and operating hours. Inspect heat losses and idle periods.'
        ],
        'transport': [
          'Review transport routes',
          'Check load factors, empty trips and distance before consolidating routes.'
        ],
        'process': [
          'Evaluate process alternatives',
          'Review material balance and process chemistry with the engineering team.'
        ],
        'refrigerant': [
          'Investigate refrigerant losses',
          'Review service records and leak repairs. Confirm the refrigerant mass balance.'
        ],
        'waste': [
          'Improve material recovery',
          'Review waste streams and treatment records before changing segregation or recovery.'
        ]
      };
      final ranked = groups.values.toList()
        ..sort((a, b) => (b['tonnes'] as num).compareTo(a['tonnes'] as num));
      return json([
        for (final g in ranked)
          {
            ...g,
                'modelStatus':model['status'],
                'reviewMonths':{for(final r in rows)
                  if(r['department']==g['department'] && r['category']==g['category'] &&
                     flaggedMonths.contains((r['period'] as String).substring(0,7)))
                    (r['period'] as String).substring(0,7)}.toList()..sort(),
            'title': guidance[g['category']]![0],
            'investigation': guidance[g['category']]![1],
            'confidence': 'Screening only',
            'reductionTonnes': null,
            'annualSavings': null,
            'cost': null,
            'assumptions':
                'Provide site-specific engineering estimates and energy prices before calculating savings.'
          }
      ]);
    }
    if (path == 'optimise' && method == 'POST') {
      final b = await body(req);
      if (mlUrl == null || mlSecret == null || mlSecret!.length < 32)
        return json({'error': 'ML service unavailable'}, 503);
      try {
        final res = await http
            .post(Uri.parse('$mlUrl/optimise'),
                headers: {
                  'content-type': 'application/json',
                  'authorization': 'Bearer $mlSecret'
                },
                body: jsonEncode(b))
            .timeout(const Duration(seconds: 20));
        if (res.statusCode != 200)
          return json({'error': 'Optimization rejected'}, 400);
        return json(jsonDecode(res.body) as Map);
      } catch (_) {
        return json({'error': 'ML service unavailable'}, 503);
      }
    }
    if (path == 'scenarios' && method == 'POST')
      return json(scenario(await body(req)));
    if (path == 'documents' && method == 'GET') {
      final ds = await store.rows(
          'SELECT id,department,filename,sha256 FROM documents WHERE factory_id=@f',
          {'f': f});
      return json([
        for (final d in ds)
          if (u['role'] != 'department' || d['department'] == u['department']) d
      ]);
    }
    if (path == 'documents' && method == 'POST') {
      final b = await body(req),
          department = requiredText(b['department'], 'department');
      dept(u, department);
      final bytes = base64Decode(b['data'] as String);
      if (bytes.isEmpty || bytes.length > 8000000)
        throw FormatException('Document must be 1 byte to 8 MB');
      final id = newId(), hash = digest(bytes);
      await store.query(
          "INSERT INTO documents(id,factory_id,department,filename,sha256,content) VALUES (@id,@f,@d,@n,@h,decode(@b,'base64'))",
          {
            'id': id,
            'f': f,
            'd': department,
            'n': requiredText(b['filename'], 'filename'),
            'h': hash,
            'b': base64Encode(bytes)
          });
      await store.audit(u, 'document.create', id, {'sha256': hash});
      return json({'id': id, 'sha256': hash}, 201);
    }
    if (path.startsWith('documents/') && method == 'GET') {
      final rs = await store.rows(
          "SELECT department,filename,sha256,encode(content,'base64') AS data FROM documents WHERE id=@id AND factory_id=@f",
          {'id': path.substring(10), 'f': f});
      if (rs.isEmpty) return json({'error': 'Not found'}, 404);
      dept(u, rs.first['department'] as String);
      return json(rs.first);
    }
    if (path == 'imports/preview' && method == 'POST') {
      final b = await body(req),
          name = requiredText(b['filename'], 'filename').toLowerCase();
      final bytes = base64Decode(b['data'] as String);
      if (bytes.length > 8000000) throw FormatException('File exceeds 8 MB');
      List<List<String>> rows;
      if (name.endsWith('.csv')) {
        rows = parseCsv(utf8.decode(bytes));
      } else if (name.endsWith('.xlsx')) {
        final book = Excel.decodeBytes(bytes);
        if (book.tables.isEmpty) throw FormatException('Empty workbook');
        rows = book.tables.values.first.rows
            .map((r) => r.map((c) => c?.value?.toString() ?? '').toList())
            .toList();
      } else if (name.endsWith('.pdf') ||
          name.endsWith('.txt') ||
          name.endsWith('.png') ||
          name.endsWith('.jpg') ||
          name.endsWith('.jpeg')) {
        if (name.endsWith('.txt'))
          return json(documentHints(utf8.decode(bytes)));
        final dir = await Directory.systemTemp.createTemp('carboniq_');
        try {
          final ext = name.split('.').last,
              file = File('${dir.path}/input.$ext');
          await file.writeAsBytes(bytes);
          final run = ext == 'pdf'
              ? await Process.run('pdftotext', [file.path, '-'])
                  .timeout(const Duration(seconds: 45))
              : await Process.run('tesseract', [file.path, 'stdout'])
                  .timeout(const Duration(seconds: 45));
          if (run.exitCode != 0 || run.stdout.toString().trim().isEmpty)
            throw FormatException(
                'No text extracted. Check OCR tools or convert scanned PDFs to images.');
          return json(documentHints(run.stdout.toString()));
        } on ProcessException {
          throw FormatException(
              'Install Poppler and Tesseract on the API host.');
        } finally {
          await dir.delete(recursive: true);
        }
      } else {
        throw FormatException('Unsupported file type');
      }
      if (rows.isEmpty || rows.length > 501)
        throw FormatException('Use 1 to 500 data rows');
      final headers = rows.first
          .map((v) => v.trim().toLowerCase().replaceAll('\ufeff', ''))
          .toList();
      return json({
        'rows': [
          for (final row in rows.skip(1))
            {
              for (int i = 0; i < headers.length; i++)
                if (i < row.length) headers[i]: row[i]
            }
        ]
      });
    }
    if (path == 'imports/commit' && method == 'POST') {
      final b = await body(req), rows = b['rows'] as List;
      if (rows.isEmpty || rows.length > 500)
        throw FormatException('Use 1 to 500 rows');
      // Validate the complete batch before writing any activity.
      for (final raw in rows) {
        final r = Map<String, dynamic>.from(raw as Map);
        dept(u, requiredText(r['department'], 'department'));
        if (!['production', 'operations'].contains(r['category'])) {
          final factor =
              await store.factor(u, requiredText(r['factorId'], 'factorId'));
          calculate(r, factor);
        } else {
          number(r['quantity'], 'quantity', positive: true);
          requiredText(r['unit'], 'unit');
          requiredText(r['process'], 'process');
          requiredText(r['activity'], 'activity');
          requiredText(r['period'], 'period');
        }
      }
      await store.pool.runTx((tx) async {
        for (final row in rows) {
          await insertActivity(u, Map<String, dynamic>.from(row as Map),
              transaction: tx);
        }
      });
      return json({'count': rows.length}, 201);
    }
    if (path == 'projects' && method == 'GET' ||
        path == 'reports' && method == 'GET') {
      final rs = await store.rows(
          'SELECT id,department,payload FROM $path WHERE factory_id=@f ORDER BY id',
          {'f': f});
      return json([
        for (final r in rs)
          if (u['role'] != 'department' || r['department'] == u['department'])
            {'id': r['id'], ...Map<String, dynamic>.from(r['payload'] as Map)}
      ]);
    }
    if (path == 'projects' && method == 'POST') {
      final b = await body(req),
          d = requiredText(b['department'], 'department');
      dept(u, d);
      final id = newId(), p = scenario(b);
      p['name'] = requiredText(b['name'], 'name');
      p['department'] = d;
      p['assumptions'] = requiredText(b['assumptions'], 'assumptions');
      final documentIds = b['documentIds'] as List? ?? [];
      for (final id in documentIds) {
        final matches = await store.rows(
          'SELECT id FROM documents WHERE id=@id AND factory_id=@f AND department=@d',
          {'id':id,'f':f,'d':d});
        if(matches.isEmpty) throw FormatException('Project evidence must belong to the same department.');
      }
      p['documentIds'] = documentIds;
      p['status'] = 'proposed';
      p['createdAt'] = DateTime.now().toUtc().toIso8601String();
      await store.query(
          'INSERT INTO projects(id,factory_id,department,payload) VALUES (@id,@f,@d,CAST(@j AS jsonb))',
          {'id': id, 'f': f, 'd': d, 'j': jsonEncode(p)});
      await store.audit(u, 'project.create', id, p);
      return json({'id': id, ...p}, 201);
    }
    if (path.startsWith('projects/') && method == 'PATCH') {
      final id = path.substring(9), b = await body(req), status = b['status'];
      if (!['proposed', 'implemented', 'paused'].contains(status))
        throw FormatException('Invalid project status');
      final rs = await store.rows(
          'SELECT department,payload FROM projects WHERE id=@id AND factory_id=@f',
          {'id': id, 'f': f});
      if (rs.isEmpty) return json({'error': 'Not found'}, 404);
      dept(u, rs.first['department'] as String);
      await store.query(
          "UPDATE projects SET payload=jsonb_set(payload,'{status}',CAST(@s AS jsonb)) WHERE id=@id AND factory_id=@f",
          {'s': jsonEncode(status), 'id': id, 'f': f});
      await store.audit(u, 'project.status', id, {'status': status});
      return json({'saved': true});
    }
    if (path == 'reports' && method == 'POST') {
      final b = await body(req),
          d = requiredText(b['department'], 'department');
      dept(u, d);
      final rows = (await store.activities(u))
          .where((r) => r['department'] == d)
          .toList();
      final bs = requiredText(b['baselineStart'], 'baselineStart'),
          be = requiredText(b['baselineEnd'], 'baselineEnd'),
          actualStart = requiredText(b['actualStart'], 'actualStart'),
          ae = requiredText(b['actualEnd'], 'actualEnd');
      for (final date in [bs, be, actualStart, ae]) {
        if (DateTime.tryParse(date) == null || date.length != 10)
          throw FormatException('Use ISO dates');
      }
      if (bs.compareTo(be) > 0 ||
          actualStart.compareTo(ae) > 0 ||
          be.compareTo(actualStart) >= 0)
        throw FormatException('Use non-overlapping chronological periods');
      List<Json> range(String start, String end) => rows
          .where((r) =>
              (r['period'] as String).compareTo(start) >= 0 &&
              (r['period'] as String).compareTo(end) <= 0)
          .toList();
      final base = range(bs, be), actual = range(actualStart, ae);
      Json totals(List<Json> list) {
        final prod = list.where((r) => r['category'] == 'production').toList();
        if (!list
            .any((r) => !['production', 'operations'].contains(r['category'])))
          throw FormatException('Each period requires emission activities');
        final units = prod.map((r) => r['unit']).toSet();
        if (prod.isEmpty || units.length != 1)
          throw FormatException(
              'Each period requires production records in one consistent unit');
        return {
          'production': prod.fold<double>(
              0, (s, r) => s + (r['quantity'] as num).toDouble()),
          'co2eKg': list.fold<double>(
              0, (s, r) => s + (r['co2eKg'] as num).toDouble()),
          'unit': units.first
        };
      }

      final bt = totals(base), at = totals(actual);
      at['conditionMultiplier'] = number(
          b['conditionMultiplier'] ?? 1, 'condition multiplier',
          positive: true);
      if (bt['unit'] != at['unit'])
        throw FormatException('Production units must match');
      final notes = requiredText(b['conditions'], 'operating conditions');
      final docs = <Json>[];
      for (final id
          in {...base, ...actual}.expand((r) => (r['documentIds'] as List))) {
        final ds = await store.rows(
            'SELECT id,filename,sha256 FROM documents WHERE id=@id AND factory_id=@f AND department=@d',
            {'id': id, 'f': f, 'd': d});
        docs.addAll(ds);
      }
      final report = {
        'department': d,
        'baselineStart': bs,
        'baselineEnd': be,
        'actualStart': actualStart,
        'actualEnd': ae,
        'conditions': notes,
        'comparison': compare(bt, at),
        'baseline': bt,
        'actual': at,
        'activities': [...base, ...actual],
        'documents': docs,
        'status': docs.isEmpty
            ? 'Self-reported estimate'
            : 'Evidence attached; independent verification pending',
        'createdAt': DateTime.now().toUtc().toIso8601String()
      };
      final id = newId();
      await store.query(
          'INSERT INTO reports(id,factory_id,department,payload) VALUES (@id,@f,@d,CAST(@j AS jsonb))',
          {'id': id, 'f': f, 'd': d, 'j': jsonEncode(report)});
      await store.audit(u, 'report.create', id, {'status': report['status']});
      return json({'id': id, ...report}, 201);
    }
    if (path.startsWith('reports/') &&
        path.endsWith('/pdf') &&
        method == 'GET') {
      final id = path.split('/')[1];
      final rs = await store.rows(
          'SELECT department,payload FROM reports WHERE id=@id AND factory_id=@f',
          {'id': id, 'f': f});
      if (rs.isEmpty) return json({'error': 'Not found'}, 404);
      dept(u, rs.first['department'] as String);
      final report = Map<String, dynamic>.from(rs.first['payload'] as Map);
      final pdf = pw.Document();
      pdf.addPage(pw.MultiPage(
          build: (_) => [
                pw.Text('CarbonIQ | Carbon reduction report',
                    style: pw.TextStyle(fontSize: 22)),
                pw.Text('Report $id'),
                pw.Text('Department: ${report['department']}'),
                pw.Text('Status: ${report['status']}'),
                pw.Text(
                    'Baseline: ${report['baselineStart']} to ${report['baselineEnd']}'),
                pw.Text(
                    'Actual: ${report['actualStart']} to ${report['actualEnd']}'),
                pw.Text('Operating conditions: ${report['conditions']}'),
                pw.SizedBox(height: 12),
                pw.Text('Comparison'),
                pw.Text(jsonEncode(report['comparison'])),
                pw.SizedBox(height: 12),
                pw.Text('Evidence and calculation snapshots'),
                for (final d in report['documents'] as List)
                  pw.Text('${d['filename']} | SHA256 ${d['sha256']}'),
                for (final r in report['activities'] as List)
                  pw.Text(
                      '${r['period']} | ${r['activity']} | ${r['quantity']} ${r['unit']} | ${r['co2eKg']} kg CO2e | ${r['quality']} | ${r['factor']?['version'] ?? 'Production'} | ${r['factor']?['source'] ?? ''}'),
                pw.Text(
                    'No independent verification or credits are issued by this report.')
              ]));
      return Response.ok(await pdf.save(), headers: {
        'content-type': 'application/pdf',
        'content-disposition': 'attachment; filename=carboniq-$id.pdf'
      });
    }
    if (path == 'credits' && method == 'GET') {
      final rs = await store.rows(
          'SELECT id,department,payload FROM credit_assessments WHERE factory_id=@f',
          {'f': f});
      return json([
        for (final r in rs)
          if (u['role'] != 'department' || r['department'] == u['department'])
            {'id': r['id'], ...Map<String, dynamic>.from(r['payload'] as Map)}
      ]);
    }
    if (path == 'credits/assess' && method == 'POST') {
      final b = await body(req);
      final department = requiredText(b['department'], 'department');
      dept(u, department);
      final projectId = requiredText(b['projectId'], 'project ID');
      final matching = await store.rows(
        'SELECT payload FROM projects WHERE id=@id AND factory_id=@f AND department=@d',
        {'id':projectId,'f':f,'d':department});
      if(matching.isEmpty) throw FormatException('Select a project in the same department.');
      final project = matching.first['payload'] as Map;
      final type = b['type'], non = b['nonObligated'] == true;
      final match = type == 'industrial-efficiency'
          ? 'BM IN02.001'
          : type == 'landfill-methane'
              ? 'BM WA03.001'
              : null;
      final result = <String, dynamic>{
        'department': department,
        'project': project['name'], 'projectId':projectId,
        'documentIds':project['documentIds'] ?? [],
        'methodologyCandidate': match,
        'status': match != null && non
            ? 'Potential fit, subject to methodology review'
            : 'Eligibility undetermined',
        'verificationStatus': 'Not validated',
        'missing': [
          if((project['documentIds'] as List? ?? []).isEmpty) 'Supporting project evidence',
          'Methodology applicability and additionality review',
          'Project design and monitoring plan',
          'Independent validation and verification',
          if (!non) 'Non-obligated status confirmation'
        ],
        'estimatedReductionTonnes':
            number(project['reductionTonnes'], 'estimated reduction'),
        'indicativeGrossUnits': match != null && non
            ? number(project['reductionTonnes'], 'estimated reduction')
                .floor()
            : null,
        'quantityAssumption':
            'One unit per tonne CO2e before deductions, subject to approved methodology and verification.',
        'issuedCredits': null,
        'source': 'https://beeindia.gov.in/view_content.php?lid=571',
        'notice': 'Estimated reductions are not issued or tradable credits.'
      };
      final id = newId();
      await store.query(
          'INSERT INTO credit_assessments(id,factory_id,department,payload) VALUES (@id,@f,@d,CAST(@j AS jsonb))',
          {'id': id, 'f': f, 'd': department, 'j': jsonEncode(result)});
      await store.audit(u, 'credit.assess', id, {'methodology': match});
      return json({'id': id, ...result}, 201);
    }
    if (path.startsWith('credits/') && method == 'PATCH') {
      final id = path.substring(8),
          b = await body(req),
          status = b['verificationStatus'];
      if (![
        'Not validated',
        'Validation pending',
        'Verification pending',
        'External review completed'
      ].contains(status)) throw FormatException('Invalid review status');
      final rs = await store.rows(
          'SELECT department FROM credit_assessments WHERE id=@id AND factory_id=@f',
          {'id': id, 'f': f});
      if (rs.isEmpty) return json({'error': 'Not found'}, 404);
      dept(u, rs.first['department'] as String);
      final reference =
          requiredText(b['reference'], 'external review reference');
      await store.query(
          "UPDATE credit_assessments SET payload=payload || CAST(@j AS jsonb) WHERE id=@id AND factory_id=@f",
          {
            'j': jsonEncode(
                {'verificationStatus': status, 'reviewReference': reference}),
            'id': id,
            'f': f
          });
      await store.audit(
          u, 'credit.review', id, {'status': status, 'reference': reference});
      return json({'saved': true});
    }
    if (path.startsWith('credits/') &&
        path.endsWith('/pdf') &&
        method == 'GET') {
      final id = path.split('/')[1];
      final rs = await store.rows(
          'SELECT department,payload FROM credit_assessments WHERE id=@id AND factory_id=@f',
          {'id': id, 'f': f});
      if (rs.isEmpty) return json({'error': 'Not found'}, 404);
      dept(u, rs.first['department'] as String);
      final p = rs.first['payload'] as Map;
      final pdf = pw.Document()
        ..addPage(pw.MultiPage(
            build: (_) => [
                  pw.Text('CarbonIQ | Credit screening report',
                      style: pw.TextStyle(fontSize: 20)),
                  pw.Text('Reference $id'),
                  pw.Text('Project: ${p['project']}'),
                  pw.Text('Department: ${p['department']}'),
                  pw.Text('Status: ${p['status']}'),
                  pw.Text(
                      'Methodology candidate: ${p['methodologyCandidate'] ?? 'None'}'),
                  pw.Text(
                      'Estimated reduction: ${p['estimatedReductionTonnes']} t CO2e'),
                  pw.Text(
                      'Indicative gross units: ${p['indicativeGrossUnits'] ?? 'Undetermined'}'),
                  pw.Text('Quantity assumption: ${p['quantityAssumption']}'),
                  pw.Text('Review status: ${p['verificationStatus']}'),
                  if (p['reviewReference'] != null)
                    pw.Text('External reference: ${p['reviewReference']}'),
                  pw.Text('Missing requirements'),
                  for (final m in p['missing'] as List) pw.Text(m.toString()),
                  pw.Text('Source: ${p['source']}'),
                  pw.Text('No credits have been issued by CarbonIQ.')
                ]));
      return Response.ok(await pdf.save(), headers: {
        'content-type': 'application/pdf',
        'content-disposition': 'attachment; filename=credit-$id.pdf'
      });
    }
    if (path == 'audit' && method == 'GET') {
      if (u['role'] != 'admin') throw const Forbidden();
      return json(await store.rows(
          'SELECT actor,action,resource,detail,created_at FROM audit WHERE factory_id=@f ORDER BY created_at DESC LIMIT 500',
          {'f': f}));
    }
    return json({'error': 'Not found'}, 404);
  }
}

class Forbidden implements Exception {
  const Forbidden();
}
