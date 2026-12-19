import 'dart:math';
import 'package:crypto/crypto.dart';

typedef Json = Map<String, dynamic>;
String newId() => List.generate(16,
        (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'))
    .join();
String digest(List<int> bytes) => sha256.convert(bytes).toString();
const ipcc =
    'https://www.ipcc-nggip.iges.or.jp/public/2006gl/pdf/2_Volume2/V2_2_Ch2_Stationary_Combustion.pdf';
const gwpSource =
    'https://www.ipcc.ch/site/assets/uploads/2018/02/WG1AR5_Chapter08_FINAL.pdf';
const gwp = {'CO2': 1.0, 'CH4': 28.0, 'N2O': 265.0};
const stationary = {
  'diesel': [74100.0, 3.0, 0.6],
  'petrol': [69300.0, 3.0, 0.6],
  'coal-bituminous': [94600.0, 10.0, 1.5],
  'natural-gas': [56100.0, 1.0, 0.1],
  'lpg': [63100.0, 1.0, 0.1]
};
List<Json> builtinFactors() => [
      for (final scope in [1, 3])
        {
          'id': 'ipcc-compost-s$scope',
          'name': 'Composting · ${scope == 1 ? 'owned' : 'third-party'}',
          'category': 'waste',
          'unit': 'tonne wet waste',
          'scope': scope,
          'boundary': scope == 1 ? 'owned' : 'third-party',
          'version': 'IPCC 2006 Vol 5 Table 4.1, 2015 corrigenda',
          'source': 'https://www.ipcc-nggip.iges.or.jp/guidelines/2006gl/vol5',
          'gwpSource': gwpSource,
          'gwpVersion': 'AR5 GWP100 without climate-carbon feedback',
          'gasesPerUnit': {'CH4': 4.0, 'N2O': 0.24},
          'applicability':
              'Biological composting of wet organic waste. Confirm ownership and treatment boundary.'
        },
      {
        'id': 'ipcc-2006-clinker',
        'name': 'Clinker calcination',
        'category': 'process',
        'unit': 'tonne clinker',
        'scope': 1,
        'boundary': 'owned',
        'version': 'IPCC 2006 Vol 3 Eq 2.4',
        'source':
            'https://www.ipcc-nggip.iges.or.jp/public/2006gl/pdf/3_Volume3/V3_2_Ch2_Mineral_Industry.pdf',
        'gwpSource': gwpSource,
        'gwpVersion': 'AR5 GWP100 without climate-carbon feedback',
        'gasesPerUnit': {'CO2': 520.0},
        'applicability':
            'Tier 1 clinker production, includes default 2% kiln dust correction. Excludes fuel combustion.'
      },
      {
        'id': 'ar5-r134a',
        'name': 'R-134a leakage',
        'category': 'refrigerant',
        'unit': 'kg leaked',
        'scope': 1,
        'boundary': 'owned',
        'version': 'IPCC AR5 Table 8.7',
        'source': gwpSource,
        'gwpSource': gwpSource,
        'gwpVersion': 'AR5 GWP100 without climate-carbon feedback',
        'gasesPerUnit': {'HFC-134a': 1.0},
        'gwpValues': {'HFC-134a': 1300.0},
        'applicability':
            'Mass of R-134a released from owned equipment. Use service records or a documented mass balance.'
      },
      for (final e in stationary.entries)
        {
          'id': 'ipcc-2006-${e.key}',
          'name': e.key,
          'category': 'fuel',
          'unit': 'GJ',
          'scope': 1,
          'boundary': 'stationary',
          'version': 'IPCC 2006 Table 2.3',
          'source': ipcc,
          'gwpSource': gwpSource,
          'gwpVersion': 'AR5 GWP100 without climate-carbon feedback',
          'gasesPerUnit': {
            'CO2': e.value[0] / 1000,
            'CH4': e.value[1] / 1000,
            'N2O': e.value[2] / 1000
          },
          'applicability':
              'Stationary manufacturing combustion, net calorific energy; match fuel grade.'
        }
    ];
double number(dynamic v, String field, {bool positive = false}) {
  final n = v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '');
  if (n == null || !n.isFinite || n < 0 || (positive && n == 0) || n > 1e15)
    throw FormatException('Invalid $field');
  return n;
}

String requiredText(dynamic v, String field) {
  final s = v?.toString().trim() ?? '';
  if (s.isEmpty || s.length > 500) throw FormatException('Invalid $field');
  return s;
}

Json calculate(Json input, Json factor) {
  final quantity = number(input['quantity'], 'quantity', positive: true);
  if (input['unit'] != factor['unit'] ||
      input['category'] != factor['category'])
    throw FormatException(
        'Activity and factor units or categories do not match.');
  final gases = Map<String, dynamic>.from(factor['gasesPerUnit'] as Map);
  double co2 = 0, equivalent = 0;
  for (final e in gases.entries) {
    final multiplier = (factor['gwpValues'] as Map?)?[e.key] ?? gwp[e.key];
    if (multiplier == null) throw FormatException('Missing GWP for ${e.key}');
    final mass = quantity * number(e.value, 'gas factor');
    if (e.key == 'CO2') co2 = mass;
    equivalent += mass * (multiplier as num).toDouble();
  }
  final quality = requiredText(input['quality'], 'quality');
  if (!['measured', 'recorded', 'estimated'].contains(quality))
    throw FormatException('Invalid data quality');
  final period = requiredText(input['period'], 'period');
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(period) ||
      DateTime.tryParse(period) == null)
    throw FormatException('Use YYYY-MM-DD');
  final scope = factor['scope'];
  if (scope != 1 && scope != 3)
    throw FormatException('Only scopes 1 and 3 are supported.');
  if (factor['boundary'] == 'third-party' && scope != 3)
    throw FormatException('Third-party activity must be Scope 3.');
  return {
    'category': factor['category'],
    'activity': requiredText(input['activity'] ?? factor['name'], 'activity'),
    'department': requiredText(input['department'], 'department'),
    'process': requiredText(input['process'], 'process'),
    'period': period,
    'quantity': quantity,
    'unit': factor['unit'],
    'quality': quality,
    'scope': scope,
    'co2Kg': co2,
    'co2eKg': equivalent,
    'co2eTonnes': equivalent / 1000,
    'factor': factor,
    'documentIds': input['documentIds'] ?? [],
    'assumptions': input['assumptions']?.toString() ?? '',
    'attributes': input['attributes'] is Map ? input['attributes'] : {},
    'formula': 'activity × gas factor × GWP100; kg CO2e / 1000 = t CO2e'
  };
}

Json validateFactor(Json f) {
  for (final key in [
    'name',
    'category',
    'unit',
    'version',
    'source',
    'applicability',
    'boundary',
    'gwpVersion',
    'gwpSource'
  ]) requiredText(f[key], key);
  if (!['fuel', 'process', 'transport', 'refrigerant', 'waste']
          .contains(f['category']) ||
      ![1, 3].contains(f['scope']))
    throw FormatException('Invalid category or scope');
  if (!['stationary', 'owned', 'third-party'].contains(f['boundary']))
    throw FormatException('Invalid boundary');
  if (f['boundary'] != 'third-party' && f['scope'] != 1)
    throw FormatException('Owned sources must be Scope 1.');
  if (!f['source'].toString().startsWith('https://') ||
      !f['gwpSource'].toString().startsWith('https://'))
    throw FormatException('Sources must be HTTPS URLs.');
  if (f['boundary'] == 'third-party' && f['scope'] != 3)
    throw FormatException('Third-party activity must be Scope 3.');
  final gases = f['gasesPerUnit'] as Map;
  if (gases.isEmpty) throw FormatException('At least one gas factor required.');
  for (final e in gases.entries) {
    number(e.value, 'gas factor');
    final mult = (f['gwpValues'] as Map?)?[e.key] ?? gwp[e.key];
    if (mult == null) throw FormatException('Provide sourced GWP for ${e.key}');
    number(mult, 'GWP', positive: true);
  }
  return {...f, 'id': newId()};
}

Json aggregate(List<Json> rows) {
  double sum = 0, co2 = 0;
  final departments = <String, double>{},
      processes = <String, double>{},
      fuels = <String, double>{},
      months = <String, double>{},
      scopes = <String, double>{};
  for (final r in rows) {
    final v = (r['co2eKg'] as num).toDouble() / 1000;
    sum += v;
    co2 += (r['co2Kg'] as num).toDouble();
    for (final pair in [
      [departments, r['department']],
      [processes, r['process']],
      [fuels, r['category'] == 'fuel' ? r['activity'] : null],
      [months, (r['period'] as String).substring(0, 7)],
      [scopes, 'Scope ${r['scope']}']
    ]) {
      if (pair[1] != null) {
        final map = pair[0] as Map<String, double>;
        final key = pair[1] as String;
        map[key] = (map[key] ?? 0) + v;
      }
    }
  }
  return {
    'totalTonnes': sum,
    'co2Kg': co2,
    'departments': departments,
    'processes': processes,
    'fuels': fuels,
    'months': months,
    'scopes': scopes,
    'recordCount': rows.length
  };
}

Json compare(Json baseline, Json actual) {
  final b = number(baseline['co2eKg'], 'baseline emissions'),
      a = number(actual['co2eKg'], 'actual emissions');
  final bp =
          number(baseline['production'], 'baseline production', positive: true),
      ap = number(actual['production'], 'actual production', positive: true);
  final condition = number(
      actual['conditionMultiplier'] ?? 1, 'condition multiplier',
      positive: true);
  final adjusted = b / bp * ap * condition;
  return {
    'baselineKg': b,
    'actualKg': a,
    'baselineIntensity': b / bp,
    'actualIntensity': a / ap,
    'adjustedBaselineKg': adjusted,
    'adjustedReductionKg': adjusted - a,
    'conditionMultiplier': condition,
    'method':
        'Baseline intensity × actual production × user-supplied operating-condition multiplier. Validate proportionality and the adjustment independently.',
    'status': 'Estimated, independent verification required'
  };
}

Json scenario(Json s) {
  final baseline =
      number(s['baselineTonnes'], 'baseline tonnes', positive: true);
  final fraction = number(s['reductionPercent'], 'reduction percent') / 100;
  if (fraction > 1) throw FormatException('Reduction exceeds 100%.');
  final cost = number(s['cost'], 'cost'),
      savings = number(s['annualSavings'], 'annual savings');
  return {
    ...s,
    'reductionTonnes': baseline * fraction,
    'projectedTonnes': baseline * (1 - fraction),
    'paybackMonths': savings > 0 ? cost / savings * 12 : null,
    'confidence': 'User assumptions',
    'status': 'Estimated, not verified'
  };
}
