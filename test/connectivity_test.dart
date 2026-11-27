import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_liste/data/sync_service.dart';

import 'harness.dart';

/// Netzstatus, der nie antwortet oder im Strom einen Fehler meldet.
class _OddConnectivity implements Connectivity {
  final _c = StreamController<List<ConnectivityResult>>.broadcast();

  @override
  Future<List<ConnectivityResult>> checkConnectivity() => Completer<List<ConnectivityResult>>().future;

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => _c.stream;
}

/// Der Netzstatus darf den Start nicht aufhalten und den Abgleich nicht dauerhaft sperren.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Netzstatus antwortet nicht oder meldet einen Fehler: im Zweifel online', () async {
    final conn = _OddConnectivity();
    final app = await makeServices(
      sync: (store, settings, c) => SyncService(store: store, settings: settings, cloud: c, connectivity: conn),
    );
    final watch = Stopwatch()..start();
    await app.sync.start();
    expect(watch.elapsed, lessThan(SyncService.connectivityTimeout * 2));
    expect(app.sync.online, isTrue);

    conn._c.add([ConnectivityResult.none]);
    await Future<void>.delayed(Duration.zero);
    expect(app.sync.online, isFalse);

    conn._c.addError(StateError('Plattform'));
    await Future<void>.delayed(Duration.zero);
    expect(app.sync.online, isTrue);
    app.sync.dispose();
  });
}
