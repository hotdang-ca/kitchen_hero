typedef Clock = DateTime Function();

DateTime systemClock() => DateTime.now().toUtc();

final class MutableClock {
  MutableClock(DateTime initialUtc) : _currentUtc = initialUtc.toUtc();

  DateTime _currentUtc;

  DateTime nowUtc() => _currentUtc;

  void set(DateTime nextUtc) {
    _currentUtc = nextUtc.toUtc();
  }

  void advance(Duration duration) {
    _currentUtc = _currentUtc.add(duration);
  }
}
