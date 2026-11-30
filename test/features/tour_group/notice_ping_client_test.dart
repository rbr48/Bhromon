import 'package:bhromon/features/tour_group/data/notice_ping_client.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeCallableResult<T> extends Fake implements HttpsCallableResult<T> {
  _FakeCallableResult(this._data);

  final T _data;

  @override
  T get data => _data;
}

class _FakeCallable extends Fake implements HttpsCallable {
  _FakeCallable(this._name, this._handler);

  final String _name;
  final Future<Object?> Function(String name, Object? params) _handler;

  @override
  Future<HttpsCallableResult<T>> call<T>([dynamic parameters]) async {
    final res = await _handler(_name, parameters);
    return _FakeCallableResult<T>(res as T);
  }
}

class _FakeFunctions extends Fake implements FirebaseFunctions {
  _FakeFunctions(this._handler);

  final Future<Object?> Function(String name, Object? params) _handler;
  final List<({String name, Object? params})> calls = [];

  @override
  HttpsCallable httpsCallable(String name, {HttpsCallableOptions? options}) {
    return _FakeCallable(name, (fnName, params) {
      calls.add((name: fnName, params: params));
      return _handler(fnName, params);
    });
  }
}

void main() {
  test('a sent reminder calls pingTourNotice and reports who waits', () async {
    final fn = _FakeFunctions(
        (_, __) async => {'status': 'sent', 'waiting': 3, 'pushes': 4});
    final result = await NoticePingClient(functions: fn)
        .ping(tourId: 't1', noticeId: 'n1');

    expect(result.status, NoticePingStatus.sent);
    expect(result.waiting, 3);
    expect(fn.calls.single.name, 'pingTourNotice');
    expect(fn.calls.single.params, {'tourId': 't1', 'noticeId': 'n1'});
  });

  test('too soon says how long to wait', () async {
    final fn = _FakeFunctions((_, __) async => {
          'status': 'refused',
          'reason': 'too_soon',
          'retryAfter': 600,
        });
    final result = await NoticePingClient(functions: fn)
        .ping(tourId: 't1', noticeId: 'n1');

    expect(result.status, NoticePingStatus.tooSoon);
    expect(result.retryAfter, const Duration(minutes: 10));
  });

  test('each refusal reads as what the admin should be told', () {
    NoticePingStatus of(String reason) => NoticePingResult.fromCallableData({
          'status': 'refused',
          'reason': reason,
          'retryAfter': 0,
        }).status;

    expect(of('nobody_waiting'), NoticePingStatus.nobodyWaiting);
    expect(of('archived'), NoticePingStatus.closed);
    expect(of('no_answer_needed'), NoticePingStatus.closed);
    expect(of('not_found'), NoticePingStatus.closed);
    expect(NoticePingResult.fromCallableData({'status': 'unknown'}).status,
        NoticePingStatus.failed);
    expect(NoticePingResult.fromCallableData('oops').status,
        NoticePingStatus.failed);
  });

  test('an exception reads as failed, not as a crash', () async {
    final fn = _FakeFunctions((_, __) async => throw FirebaseFunctionsException(
          code: 'unavailable',
          message: 'offline',
        ));
    final result = await NoticePingClient(functions: fn)
        .ping(tourId: 't1', noticeId: 'n1');

    expect(result.status, NoticePingStatus.failed);
  });
}
