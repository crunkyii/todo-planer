import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:todo_liste/data/field_merge.dart';
import 'package:todo_liste/data/local_db.dart';

/// Kleine Tabelle mit zwei Feld-Gruppen – so bleiben die Fälle unten lesbar.
const _t = TableSpec(
  'demo',
  ['id'],
  {'id': 'TEXT', 'a': 'TEXT', 'b': 'TEXT', 'updated_at': 'TEXT', 'field_times': 'TEXT'},
  groups: {
    'a': ['a'],
    'b': ['b'],
  },
);
const _plain = TableSpec('plain', ['id'], {'id': 'TEXT', 'a': 'TEXT', 'updated_at': 'TEXT'});

String _at(int minute) => DateTime.utc(2026, 1, 1, 10, minute).toIso8601String();

Map<String, Object?> _row(String a, String b, {required int ta, required int tb, bool asText = false}) {
  final times = {'a': _at(ta), 'b': _at(tb)};
  return {
    'id': '1',
    'a': a,
    'b': b,
    'updated_at': _at(ta > tb ? ta : tb),
    'field_times': asText ? jsonEncode(times) : times,
  };
}

void main() {
  group('validFieldTimes', () {
    Map<String, Object?> r(Object? times, [Object? at = '2026-01-01T10:05:00.000Z']) => {
      'updated_at': at,
      'field_times': times,
    };

    test('brauchbar: als Map und als JSON-Text, mit Z und mit +00:00', () {
      final want = {'a': DateTime.utc(2026, 1, 1, 10, 5), 'b': DateTime.utc(2026, 1, 1, 10)};
      expect(validFieldTimes(r({'a': '2026-01-01T10:05:00Z', 'b': '2026-01-01T10:00:00+00:00'})), want);
      expect(validFieldTimes(r(jsonEncode({'a': '2026-01-01T10:05:00Z', 'b': '2026-01-01T10:00:00Z'}))), want);
    });

    test('jüngster Zeitstempel muss genau updated_at sein', () {
      expect(validFieldTimes(r({'a': '2026-01-01T10:04:00Z'})), isNull, reason: 'älter (alte App änderte updated_at)');
      expect(validFieldTimes(r({'a': '2026-01-01T10:06:00Z'})), isNull, reason: 'jünger als updated_at');
    });

    for (final (name, times) in <(String, Object?)>[
      ('null', null),
      ('leerer Text', ''),
      ('leeres Objekt', '{}'),
      ('leere Map', <String, Object?>{}),
      ('JSON-Liste', '[]'),
      ('Zahl als Text', '5'),
      ('kaputter Text', '{"a":'),
      ('Wert null', {'a': null}),
      ('Wert Zahl', {'a': 5}),
      ('kaputtes Datum', {'a': 'gestern'}),
    ]) {
      test('unbrauchbar: $name → null', () => expect(validFieldTimes(r(times)), isNull));
    }

    test('updated_at fehlt oder ist kaputt → null', () {
      expect(validFieldTimes(r({'a': '2026-01-01T10:05:00Z'}, null)), isNull);
      expect(validFieldTimes(r({'a': '2026-01-01T10:05:00Z'}, 'kaputt')), isNull);
    });
  });

  group('mergeRemote: feldweise', () {
    test('Server bringt nichts Neues → null', () {
      expect(mergeRemote(_t, _row('x', 'y', ta: 1, tb: 2), _row('x', 'y', ta: 1, tb: 2)), isNull);
    });

    test('nur der Server ist neuer → übernommen, nicht voraus', () {
      final r = mergeRemote(_t, _row('x', 'y', ta: 1, tb: 2), _row('X', 'y', ta: 3, tb: 2))!;
      expect((r.row['a'], r.row['b'], r.ahead), ('X', 'y', false));
      expect(r.row['updated_at'], _at(3));
      expect(r.row['field_times'], {'a': _at(3), 'b': _at(2)});
    });

    test('nur das Gerät ist neuer → null (die Zeile geht ohnehin hoch)', () {
      expect(mergeRemote(_t, _row('X', 'y', ta: 3, tb: 2), _row('x', 'y', ta: 1, tb: 2)), isNull);
    });

    test('beide neuer, in verschiedenen Gruppen → zusammengeführt und voraus', () {
      final local = _row('x', 'Y', ta: 1, tb: 5), remote = _row('X', 'y', ta: 4, tb: 2);
      final r = mergeRemote(_t, local, remote)!;
      expect((r.row['a'], r.row['b'], r.ahead), ('X', 'Y', true));
      expect(r.row['updated_at'], _at(5));
      expect(r.row['field_times'], {'a': _at(4), 'b': _at(5)});
    });

    test('Gleichstand: gleicher Wert → nichts; anderer Wert → der Server gewinnt', () {
      expect(mergeRemote(_t, _row('x', 'y', ta: 3, tb: 2), _row('x', 'y', ta: 3, tb: 2)), isNull);
      final r = mergeRemote(_t, _row('x', 'y', ta: 3, tb: 2), _row('X', 'y', ta: 3, tb: 2))!;
      expect((r.row['a'], r.ahead), ('X', false));
    });

    test('Gruppe fehlt am Server (ältere App): lokaler Wert bleibt und geht wieder hoch', () {
      final local = _row('x', 'LOKAL', ta: 1, tb: 2);
      final remote = {..._row('X', 'alt', ta: 3, tb: 0), 'field_times': {'a': _at(3)}, 'updated_at': _at(3)};
      final r = mergeRemote(_t, local, remote)!;
      expect((r.row['a'], r.row['b'], r.ahead), ('X', 'LOKAL', true));
      expect(r.row['field_times'], {'a': _at(3), 'b': _at(2)});
    });

    test('Gruppe fehlt lokal: zählt mit dem lokalen updated_at', () {
      final local = {..._row('x', 'y', ta: 4, tb: 0), 'field_times': {'a': _at(4)}, 'updated_at': _at(4)};
      final r = mergeRemote(_t, local, _row('x', 'Y', ta: 4, tb: 6))!;
      expect((r.row['b'], r.ahead), ('Y', false));
      // Server älter als das lokale updated_at → bleibt lokal.
      expect(mergeRemote(_t, local, _row('x', 'Y', ta: 4, tb: 3)), isNull);
    });

    test('unbekannte Gruppe am Server wird nicht übernommen', () {
      final remote = {
        ..._row('x', 'y', ta: 1, tb: 2),
        'field_times': {'a': _at(1), 'b': _at(2), 'neu': _at(9)},
        'updated_at': _at(9),
      };
      expect(mergeRemote(_t, _row('x', 'y', ta: 1, tb: 2), remote), isNull);
    });
  });

  group('mergeRemote: ganze Zeile', () {
    Map<String, Object?> noTimes(Map<String, Object?> r) => {...r, 'field_times': null};

    test('Tabelle ohne Gruppen: der neuere Stand gewinnt ganz', () {
      final local = {'id': '1', 'a': 'x', 'updated_at': _at(2)};
      expect(mergeRemote(_plain, local, {'id': '1', 'a': 'X', 'updated_at': _at(2)}), isNull, reason: 'gleich alt');
      expect(mergeRemote(_plain, local, {'id': '1', 'a': 'X', 'updated_at': _at(1)}), isNull);
      final r = mergeRemote(_plain, local, {'id': '1', 'a': 'X', 'updated_at': _at(3)})!;
      expect((r.row['a'], r.ahead), ('X', false));
      expect(r.row.containsKey('field_times'), isFalse);
    });

    test('Stempel nur lokal: Server neuer → ganze Zeile, ohne Stempel', () {
      final r = mergeRemote(_t, _row('x', 'Y', ta: 1, tb: 5), noTimes(_row('X', 'y', ta: 6, tb: 0)))!;
      expect((r.row['a'], r.row['b'], r.ahead), ('X', 'y', false));
      expect(r.row['field_times'], isNull);
      expect(mergeRemote(_t, _row('x', 'Y', ta: 1, tb: 5), noTimes(_row('X', 'y', ta: 4, tb: 0))), isNull);
    });

    test('Stempel nur am Server: Server neuer → ganze Zeile samt Stempeln', () {
      final r = mergeRemote(_t, noTimes(_row('x', 'Y', ta: 1, tb: 5)), _row('X', 'y', ta: 6, tb: 2))!;
      expect((r.row['a'], r.row['b']), ('X', 'y'));
      expect(r.row['field_times'], {'a': _at(6), 'b': _at(2)});
      expect(mergeRemote(_t, noTimes(_row('x', 'Y', ta: 1, tb: 5)), _row('X', 'y', ta: 3, tb: 2)), isNull);
    });

    test('Stempel auf keiner Seite', () {
      final r = mergeRemote(_t, noTimes(_row('x', 'y', ta: 1, tb: 0)), noTimes(_row('X', 'y', ta: 2, tb: 0)))!;
      expect((r.row['a'], r.row['field_times']), ('X', null));
    });

    test('lokale Stempel als JSON-Text werden gelesen', () {
      final r = mergeRemote(_t, _row('x', 'Y', ta: 1, tb: 5, asText: true), _row('X', 'y', ta: 4, tb: 2))!;
      expect((r.row['a'], r.row['b'], r.ahead), ('X', 'Y', true));
    });
  });
}
