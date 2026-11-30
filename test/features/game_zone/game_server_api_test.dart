import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bhromon/features/game_zone/data/card29_api.dart';
import 'package:bhromon/features/game_zone/data/carrom_api.dart';
import 'package:bhromon/features/game_zone/data/teen_patti_api.dart';

class _FakeHttpsCallableResult<T> extends Fake
    implements HttpsCallableResult<T> {
  _FakeHttpsCallableResult(this._data);

  final T _data;

  @override
  T get data => _data;
}

class _FakeHttpsCallable extends Fake implements HttpsCallable {
  _FakeHttpsCallable(this._name, this._handler);

  final String _name;
  final Future<dynamic> Function(String name, dynamic parameters) _handler;

  @override
  Future<HttpsCallableResult<T>> call<T>([dynamic parameters]) async {
    final result = await _handler(_name, parameters);
    return _FakeHttpsCallableResult<T>(result as T);
  }
}

class _FakeFirebaseFunctions extends Fake implements FirebaseFunctions {
  final List<({String name, dynamic payload})> calls = [];
  FirebaseFunctionsException? nextError;
  Map<String, dynamic> responses = const {
    'card29Advance': {'status': 'bot'},
    'teenPattiAdvance': {'status': 'auto'},
    'carromAdvance': {'status': 'bot'},
  };

  @override
  HttpsCallable httpsCallable(String name, {HttpsCallableOptions? options}) {
    return _FakeHttpsCallable(name, (fnName, parameters) async {
      calls.add((name: fnName, payload: parameters));
      final err = nextError;
      if (err != null) {
        nextError = null;
        throw err;
      }
      return responses[fnName] ?? <String, dynamic>{'status': 'ok'};
    });
  }
}

void main() {
  group('Card29Api Firebase Functions calls', () {
    late _FakeFirebaseFunctions functions;

    setUp(() {
      functions = _FakeFirebaseFunctions();
    });

    test('start, act, advance, leave call Firebase Cloud Functions', () async {
      final api = Card29Api(functions: functions);

      await api.start(tourId: 't1', gameId: 'g1');
      expect(functions.calls.last.name, 'card29Start');
      expect(functions.calls.last.payload, {'tourId': 't1', 'gameId': 'g1'});

      await api.act(
        tourId: 't1',
        gameId: 'g1',
        action: {'type': 'bid', 'bid': 16},
        expectedStep: 3,
      );
      expect(functions.calls.last.name, 'card29Act');
      expect(functions.calls.last.payload, {
        'tourId': 't1',
        'gameId': 'g1',
        'action': {'type': 'bid', 'bid': 16},
        'expectedStep': 3,
      });

      final status = await api.advance(
        tourId: 't1',
        gameId: 'g1',
        expectedStep: 4,
      );
      expect(status, 'bot');
      expect(functions.calls.last.name, 'card29Advance');

      await api.leave(tourId: 't1', gameId: 'g1');
      expect(functions.calls.last.name, 'card29Leave');
    });

    test('propagates FirebaseFunctionsException from server', () async {
      final api = Card29Api(functions: functions);
      functions.nextError = FirebaseFunctionsException(
        message: 'Cannot play trump before reveal.',
        code: 'invalid-argument',
      );

      await expectLater(
        () => api.act(
          tourId: 't1',
          gameId: 'g1',
          action: {'type': 'illegal'},
          expectedStep: 1,
        ),
        throwsA(
          isA<FirebaseFunctionsException>()
              .having((e) => e.code, 'code', 'invalid-argument')
              .having(
                (e) => e.message,
                'message',
                'Cannot play trump before reveal.',
              ),
        ),
      );
    });
  });

  group('TeenPattiApi Firebase Functions calls', () {
    late _FakeFirebaseFunctions functions;

    setUp(() {
      functions = _FakeFirebaseFunctions();
    });

    test('start, act, advance, leave call Firebase Cloud Functions', () async {
      final api = TeenPattiApi(functions: functions);

      await api.start(tourId: 't1', gameId: 'g2');
      expect(functions.calls.last.name, 'teenPattiStart');

      await api.act(
        tourId: 't1',
        gameId: 'g2',
        action: {'type': 'chaal', 'amount': 20},
        expectedStep: 5,
      );
      expect(functions.calls.last.name, 'teenPattiAct');
      expect(functions.calls.last.payload['expectedStep'], 5);

      final status = await api.advance(
        tourId: 't1',
        gameId: 'g2',
        expectedStep: 6,
      );
      expect(status, 'auto');
      expect(functions.calls.last.name, 'teenPattiAdvance');

      await api.leave(tourId: 't1', gameId: 'g2');
      expect(functions.calls.last.name, 'teenPattiLeave');
    });

    test('propagates FirebaseFunctionsException from server', () async {
      final api = TeenPattiApi(functions: functions);
      functions.nextError = FirebaseFunctionsException(
        message: 'Not your turn.',
        code: 'failed-precondition',
      );

      await expectLater(
        () => api.act(
          tourId: 't1',
          gameId: 'g2',
          action: {'type': 'pack'},
          expectedStep: 2,
        ),
        throwsA(
          isA<FirebaseFunctionsException>()
              .having((e) => e.code, 'code', 'failed-precondition')
              .having((e) => e.message, 'message', 'Not your turn.'),
        ),
      );
    });
  });

  group('CarromApi Firebase Functions calls', () {
    late _FakeFirebaseFunctions functions;

    setUp(() {
      functions = _FakeFirebaseFunctions();
    });

    test(
      'start, shoot, advance, leave call Firebase Cloud Functions',
      () async {
        final api = CarromApi(functions: functions);

        await api.start(tourId: 't1', gameId: 'g3');
        expect(functions.calls.last.name, 'carromStart');

        await api.shoot(
          tourId: 't1',
          gameId: 'g3',
          x: 0.25,
          angle: 1.57,
          power: 0.85,
          expectedStep: 7,
        );
        expect(functions.calls.last.name, 'carromShoot');
        expect(functions.calls.last.payload['shot'], {
          'x': 0.25,
          'angle': 1.57,
          'power': 0.85,
        });

        final status = await api.advance(
          tourId: 't1',
          gameId: 'g3',
          expectedStep: 8,
        );
        expect(status, 'bot');
        expect(functions.calls.last.name, 'carromAdvance');

        await api.leave(tourId: 't1', gameId: 'g3');
        expect(functions.calls.last.name, 'carromLeave');
      },
    );

    test('propagates FirebaseFunctionsException from server', () async {
      final api = CarromApi(functions: functions);
      functions.nextError = FirebaseFunctionsException(
        message: 'Out of date board step.',
        code: 'aborted',
      );

      await expectLater(
        () => api.shoot(
          tourId: 't1',
          gameId: 'g3',
          x: 0.0,
          angle: 0.0,
          power: 0.5,
          expectedStep: 1,
        ),
        throwsA(
          isA<FirebaseFunctionsException>()
              .having((e) => e.code, 'code', 'aborted')
              .having((e) => e.message, 'message', 'Out of date board step.'),
        ),
      );
    });
  });
}
