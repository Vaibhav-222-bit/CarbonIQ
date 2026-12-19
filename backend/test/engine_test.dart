import '../lib/engine.dart';
import '../lib/csv.dart';

void check(bool ok, String message) {
  if (!ok) throw StateError(message);
}

void main() {
  final f = builtinFactors().firstWhere((f) => f['id'] == 'ipcc-2006-diesel');
  final r = calculate({
    'category': 'fuel',
    'unit': 'GJ',
    'quantity': 10,
    'quality': 'recorded',
    'period': '2026-01-01',
    'department': 'Kiln',
    'process': 'Heating',
    'activity': 'Diesel'
  }, f);
  check((r['co2Kg'] as double) == 741, 'CO2 factor');
  check(
      ((r['co2eKg'] as double) - (741 + 0.03 * 28 + 0.006 * 265)).abs() < 1e-8,
      'CO2e calculation');
  final c = compare(
      {'co2eKg': 1000, 'production': 100}, {'co2eKg': 800, 'production': 80});
  check(c['adjustedReductionKg'] == 0,
      'Lower production is not an efficiency gain');
  final s = scenario({
    'baselineTonnes': 100,
    'reductionPercent': 20,
    'cost': 1000,
    'annualSavings': 500
  });
  check(s['reductionTonnes'] == 20 && s['paybackMonths'] == 24,
      'Scenario calculation');
  check(parseCsv('a,b\n"hello, world","a""b"')[1][1] == 'a"b', 'CSV quoting');
  bool rejected = false;
  try {
    calculate({'category': 'fuel', 'unit': 'litres', 'quantity': 10}, f);
  } on FormatException {
    rejected = true;
  }
  check(rejected, 'Unit mismatch must be rejected');
  print('Engine checks passed');
}
