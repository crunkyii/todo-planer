import 'package:flutter_test/flutter_test.dart';
import 'package:todo_liste/data/models.dart';

/// Kleine Tests für die Datenmodelle selbst (IDs, Grenzen, Rückfallwerte von `fromJson`).
void main() {
  final uuid4 = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');

  test('newId: gültige, eindeutige UUID v4 (Spalten in Supabase sind vom Typ uuid)', () {
    final ids = {for (var i = 0; i < 1000; i++) newId()};
    expect(ids, hasLength(1000));
    for (final id in ids) {
      expect(id, matches(uuid4));
    }
  });

  test('derivedId: gleiche Eingabe, gleiche ID; Form einer UUID v8', () {
    expect(derivedId('a'), derivedId('a'));
    expect(derivedId('a'), isNot(derivedId('b')));
    expect(derivedId('a'), matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-8[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
  });

  test('isOldDone: Grenze genau bei doneKeepLocal', () {
    final now = DateTime.utc(2026, 5, 20, 12);
    Task done(Duration ago) => Task(
      id: newId(),
      title: 't',
      categoryId: 'c',
      dueDate: DateTime(2026, 5, 1),
      dueTime: null,
      done: true,
      doneAt: now.subtract(ago),
      createdAt: now,
      updatedAt: now,
    );
    expect(done(doneKeepLocal - const Duration(seconds: 1)).isOldDone(now), isFalse);
    expect(done(doneKeepLocal).isOldDone(now), isFalse, reason: 'genau 7 Tage zählt noch nicht als alt');
    expect(done(doneKeepLocal + const Duration(seconds: 1)).isOldDone(now), isTrue);
    final open = done(const Duration(days: 30))..done = false;
    expect(open.isOldDone(now), isFalse);
  });

  group('BoardColumn.fromJson', () {
    test('fehlende oder fremde optionale Felder fallen auf Standardwerte (älteres Schema)', () {
      final c = BoardColumn.fromJson({
        'id': 'x',
        'name': 'Spalte',
        'color': '#3D9BE9',
        'position': 2,
        'updated_at': '2026-05-01T10:00:00.000Z',
        'status': 'xyz',
      });
      expect(c.categories, isEmpty);
      expect(c.periods, isEmpty);
      expect(c.status, ColumnStatus.all);
      expect(c.query, '');
      expect(c.deleted, isFalse);
      expect(c.position, 2);
      c.categories.add('a'); // die Liste ist veränderbar (nicht der const-Standardwert)
      expect(c.categories, ['a']);
    });

    test('Rundlauf fromJson(toJson()) mit Kategorien und Zeiträumen', () {
      final c = BoardColumn(
        id: 'x',
        name: 'Spalte',
        color: '#3D9BE9',
        position: 1,
        updatedAt: DateTime.utc(2026, 5, 1, 10),
        categories: ['a', 'b'],
        periods: ['today', 'week'],
        status: ColumnStatus.done,
        query: 'Milch',
        deleted: true,
      );
      final back = BoardColumn.fromJson(c.toJson());
      expect(back.toJson(), c.toJson());
      // SQLite liefert Wahrheitswerte als 1, Supabase als true
      expect(BoardColumn.fromJson({...c.toJson(), 'deleted': 1}).deleted, isTrue);
    });
  });
}
