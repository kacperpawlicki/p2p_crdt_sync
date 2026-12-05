import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'connection.dart';
import 'connection_closed_exception.dart';
import 'connection_failed_exception.dart';
import 'nearby_endpoint.dart';
import 'transport.dart';
import 'transport_id.dart';

/// A simulated radio range for tests. Transports on the same network can find
/// and connect to each other, like phones lying next to each other. An
/// unreliable network also simulates a poor link: connections break and
/// messages arrive late.
final class InMemoryNetwork {
  /// The chance that sending a message breaks the connection.
  final double breakChance;

  /// The longest delay of a message, in turns of the event loop.
  final int maxDelay;

  final Random _random;
  final Map<String, InMemoryTransport> _transports = {};

  // With no faults, the random numbers change nothing.
  InMemoryNetwork() : breakChance = 0, maxDelay = 0, _random = Random(0);

  InMemoryNetwork.unreliable(
    this._random, {
    required this.breakChance,
    required this.maxDelay,
  });

  bool _breaksNow() => _random.nextDouble() < breakChance;

  int _nextDelay() => _random.nextInt(maxDelay + 1);
}

/// A simulated [Transport] for tests. It behaves like a real transport, but
/// passes messages between objects in memory instead of over Bluetooth, so
/// synchronization can be tested without phones.
final class InMemoryTransport implements Transport {
  static const defaultMaxMessageSize = 1024 * 1024;
  static const defaultMaxConnections = 4;

  final InMemoryNetwork _network;
  final String address;

  @override
  final int maxMessageSize;

  final int maxConnections;

  final _nearby = StreamController<NearbyEndpoint>();
  final _incoming = StreamController<Connection>();
  final List<_InMemoryConnection> _connections = [];
  TransportId? _advertisedAs;
  bool _stopped = false;

  InMemoryTransport(
    this._network, {
    required this.address,
    this.maxMessageSize = defaultMaxMessageSize,
    this.maxConnections = defaultMaxConnections,
  }) {
    _network._transports[address] = this;
  }

  @override
  Stream<NearbyEndpoint> get nearby => _nearby.stream;

  @override
  Stream<Connection> get incoming => _incoming.stream;

  bool get _hasFreeConnection {
    final open = _connections.where((connection) => !connection._isClosed);
    return open.length < maxConnections;
  }

  @override
  Future<void> start({required TransportId advertiseAs}) async {
    if (_advertisedAs != null || _stopped) {
      throw StateError('A transport can be started only once');
    }
    _advertisedAs = advertiseAs;
    for (final other in _network._transports.values) {
      if (_isNearby(other)) {
        _nearby.add(NearbyEndpoint(other.address));
        other._nearby.add(NearbyEndpoint(address));
      }
    }
  }

  @override
  Future<Connection> connect(NearbyEndpoint endpoint) async {
    final other = _network._transports[endpoint.id];
    if (other == null || !_isNearby(other)) {
      throw ConnectionFailedException('$endpoint is not nearby');
    }
    if (!_hasFreeConnection) {
      throw const ConnectionFailedException('Connection limit reached');
    }
    if (!other._hasFreeConnection) {
      throw ConnectionFailedException('$endpoint reached its connection limit');
    }

    final mine = _InMemoryConnection(_network, maxMessageSize);
    final theirs = _InMemoryConnection(_network, other.maxMessageSize);
    mine._peer = theirs;
    theirs._peer = mine;
    _connections.add(mine);
    other._connections.add(theirs);
    other._incoming.add(theirs);
    return mine;
  }

  @override
  Future<void> stop() async {
    _stopped = true;
    _advertisedAs = null;
    for (final connection in _connections) {
      await connection.close();
    }
    // Not awaited: closing a stream finishes only once someone listens to it.
    unawaited(_nearby.close());
    unawaited(_incoming.close());
  }

  bool _isNearby(InMemoryTransport other) =>
      other != this &&
      _advertisedAs != null &&
      other._advertisedAs == _advertisedAs;
}

/// One end of a connection. A connection is a pair of these, one for each
/// transport, and each end sends to the other.
final class _InMemoryConnection implements Connection {
  final InMemoryNetwork _network;
  final int _maxMessageSize;
  late final _InMemoryConnection _peer;
  final _messages = StreamController<Uint8List>();
  final _done = Completer<void>();
  final List<Uint8List> _inFlight = [];

  _InMemoryConnection(this._network, this._maxMessageSize);

  bool get _isClosed => _done.isCompleted;

  @override
  Stream<Uint8List> get messages => _messages.stream;

  @override
  Future<void> get done => _done.future;

  @override
  Future<void> send(Uint8List message) async {
    if (_isClosed) throw const ConnectionClosedException();
    if (message.length > _maxMessageSize) {
      throw ArgumentError('Longer than $_maxMessageSize bytes', 'message');
    }
    if (_network._breaksNow()) {
      await close();
      throw const ConnectionClosedException();
    }
    _peer._inFlight.add(message);
    unawaited(_peer._deliverOneAfter(_network._nextDelay()));
  }

  @override
  Future<void> close() async {
    _closeEnd();
    _peer._closeEnd();
  }

  Future<void> _deliverOneAfter(int turns) async {
    for (var i = 0; i < turns; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    // The oldest message goes first, so delays never change the order.
    if (_inFlight.isNotEmpty) {
      _messages.add(_inFlight.removeAt(0));
    }
  }

  void _closeEnd() {
    if (_isClosed) return;
    _inFlight.clear();
    _messages.close();
    _done.complete();
  }
}
