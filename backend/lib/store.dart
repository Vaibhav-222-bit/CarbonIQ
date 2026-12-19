import 'dart:convert';
import 'dart:io';
import 'package:postgres/postgres.dart';
import 'engine.dart';

class Store {
  final Pool pool;
  Store(this.pool);
  Future<void> init() async {
    final file = File('db/schema.sql').existsSync()
        ? File('db/schema.sql')
        : File('backend/db/schema.sql');
    for (final sql in (await file.readAsString()).split(';')) {
      if (sql.trim().isNotEmpty) await pool.execute(sql);
    }
    await pool.execute('DELETE FROM auth_sessions WHERE expires_at<=now()');
    await pool.execute('DELETE FROM auth_attempts WHERE window_end<=now()');
    for (final f in builtinFactors()) {
      await query(
          'INSERT INTO factors(id,definition) VALUES (@id,CAST(@data AS jsonb)) ON CONFLICT DO NOTHING',
          {'id': f['id'], 'data': jsonEncode(f)});
    }
  }

  Future<Result> query(String sql, Map<String, dynamic> params) =>
      pool.execute(Sql.named(sql), parameters: params);
  Future<List<Json>> rows(String sql, Map<String, dynamic> params) async =>
      (await query(sql, params)).map((r) => r.toColumnMap()).toList();
  Future<void> audit(
      Json user, String action, String resource, Json detail) async {
    await query(
        'INSERT INTO audit(id,factory_id,actor,action,resource,detail) VALUES (@id,@f,@u,@a,@r,CAST(@d AS jsonb))',
        {
          'id': newId(),
          'f': user['factory_id'],
          'u': user['id'],
          'a': action,
          'r': resource,
          'd': jsonEncode(detail)
        });
  }

  Future<List<Json>> activities(Json user) async {
    final scoped = user['role'] == 'department';
    final list = await rows(
        'SELECT id,payload FROM activities WHERE factory_id=@f '
        '${scoped ? "AND department=@d " : ""} ORDER BY period,id',
        {'f': user['factory_id'],if(scoped) 'd':user['department']});
    return [
      for (final r in list)
        if (user['role'] != 'department' ||
            (r['payload'] as Map)['department'] == user['department'])
          {'id': r['id'], ...Map<String, dynamic>.from(r['payload'] as Map)}
    ];
  }

  Future<Json> summary(Json user, String? year) async {
    final scoped=user['role']=='department';
    final where="factory_id=@f ${scoped ? 'AND department=@d ' : ''}"
      "${year!=null ? 'AND EXTRACT(YEAR FROM period)=CAST(@year AS integer) ' : ''}";
    final params=<String,dynamic>{'f':user['factory_id'],if(scoped) 'd':user['department'],if(year!=null) 'year':year};
    const emissions=" AND payload->>'category' NOT IN ('production','operations')";
    const kg="CAST(payload->>'co2eKg' AS double precision)";
    final totals=await rows("SELECT COALESCE(SUM($kg),0) AS kg, COALESCE(SUM(CAST(payload->>'co2Kg' AS double precision)),0) AS co2, COUNT(*) AS count FROM activities WHERE $where $emissions",params);
    final groups=<String,Json>{};
    final dimensions={
      'departments':'department', 'processes':"payload->>'process'",
      'fuels':"payload->>'activity'", 'months':"to_char(period,'YYYY-MM')",
      'scopes':"concat('Scope ',payload->>'scope')"
    };
    for(final e in dimensions.entries) {
      final rs=await rows("SELECT ${e.value} AS key, SUM($kg)/1000 AS value FROM activities WHERE $where $emissions "
       "${e.key=='fuels' ? "AND payload->>'category'='fuel' " : ''} GROUP BY ${e.value}",params);
      groups[e.key]={for(final r in rs) r['key'].toString():r['value']};
    }
    final prod=await rows("SELECT payload->>'unit' AS unit,SUM(CAST(payload->>'quantity' AS double precision)) AS quantity FROM activities WHERE $where AND payload->>'category'='production' GROUP BY payload->>'unit'",params);
    final quality=await rows("SELECT payload->>'quality' AS quality,COUNT(*) AS count FROM activities WHERE $where GROUP BY payload->>'quality'",params);
    final total=(totals.first['kg'] as num).toDouble();
    final production={for(final r in prod) r['unit'].toString():r['quantity']};
    return {...groups,'totalTonnes':total/1000,'co2Kg':totals.first['co2'],
      'recordCount':totals.first['count'],'production':production,
      'quality':{for(final r in quality) r['quality'].toString():r['count']},
      'intensityKgPerUnit':prod.length==1 && (prod.first['quantity'] as num)>0
        ? total/(prod.first['quantity'] as num) : null};
  }

  Future<List<Json>> activityPage(Json user, int limit, int offset) async {
    final scoped = user['role'] == 'department';
    final list = await rows(
      'SELECT id,payload FROM activities WHERE factory_id=@f '
      '${scoped ? "AND department=@d " : ""}'
      'ORDER BY period DESC,id DESC LIMIT @limit OFFSET @offset',
      {'f':user['factory_id'],if(scoped) 'd':user['department'],'limit':limit,'offset':offset});
    return [
      for(final r in list) {'id':r['id'], ...Map<String,dynamic>.from(r['payload'] as Map)}
    ];
  }

  Future<Json> factor(Json user, String id, {TxSession? transaction}) async {
    const sql =
        'SELECT definition FROM factors WHERE id=@id AND (factory_id IS NULL OR factory_id=@f)';
    final params = {'id': id, 'f': user['factory_id']};
    final rs = transaction == null
        ? await rows(sql, params)
        : (await transaction.execute(Sql.named(sql), parameters: params))
            .map((r) => r.toColumnMap())
            .toList();
    if (rs.isEmpty) throw FormatException('Unknown emission factor');
    return Map<String, dynamic>.from(rs.first['definition'] as Map);
  }
}
