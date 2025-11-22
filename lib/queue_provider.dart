import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import 'local_queue_service.dart';
import 'geolocation_service.dart';
import 'location_utils.dart';
import 'connectivity_service.dart';

class QueueProvider extends ChangeNotifier {
  final SupabaseClient _supabase;
  final LocalQueueService _localDb;
  final GeolocationService _geoService;
  final ConnectivityService? _connectivityService;

  List<Map<String, dynamic>> _clients = [];
  List<Map<String, dynamic>> get clients => _clients;

  List<Map<String, dynamic>> _rooms = [];
  List<Map<String, dynamic>> get rooms => _rooms;

  RealtimeChannel? _subscription;
  String? _currentRoomId;

  QueueProvider({
    SupabaseClient? supabase,
    LocalQueueService? localDb,
    GeolocationService? geoService,
    ConnectivityService? connectivityService,
  })  : _supabase = supabase ?? Supabase.instance.client,
        _localDb = localDb ?? LocalQueueService(),
        _geoService = geoService ?? GeolocationService(),
        _connectivityService = connectivityService {
    // Listen to connectivity changes
    _connectivityService?.addListener(_onConnectivityChanged);
  }

  void _onConnectivityChanged() {
    if (_connectivityService?.isOnline == true) {
      debugPrint('Back online - syncing data');
      _syncLocalToRemote();
    }
  }

  Future<void> initialize() async {
    await fetchWaitingRooms();
  }

  Future<void> fetchWaitingRooms() async {
    try {
      final response = await _supabase.from('waiting_rooms').select();
      _rooms = List<Map<String, dynamic>>.from(response);
      notifyListeners();
      debugPrint('Fetched ${_rooms.length} waiting rooms');
    } catch (e) {
      debugPrint('Error fetching waiting rooms: $e');
    }
  }

  Future<void> loadQueueForRoom(String roomId) async {
    _currentRoomId = roomId;
    await _loadQueue(roomId);
  }

  Future<void> _loadQueue(String roomId) async {
    try {
      // 1. Load from local DB
      final localClients = await _localDb.getClients();
      _clients = List<Map<String, dynamic>>.from(
        localClients.where((c) => c['waiting_room_id'] == roomId),
      );
      notifyListeners();

      // 2. Sync unsynced records
      await _syncLocalToRemote();

      // 3. Fetch from Supabase
      await _fetchFromSupabase(roomId);

      // 4. Subscribe to real-time updates for this room
      subscribeToRoom(roomId);
    } catch (e) {
      debugPrint('Error loading queue: $e');
    }
  }

  Future<void> _fetchFromSupabase(String roomId) async {
    try {
      final response = await _supabase
          .from('clients')
          .select()
          .eq('waiting_room_id', roomId)
          .order('created_at', ascending: true);

      _clients = List<Map<String, dynamic>>.from(response);
      notifyListeners();

      // Update local DB
      for (var client in _clients) {
        await _localDb.insertClientLocally({
          ...client,
          'is_synced': 1,
        });
      }
    } catch (e) {
      debugPrint('Error fetching from Supabase: $e');
    }
  }

  Future<String?> _findNearestRoom(double clientLat, double clientLng) async {
    if (_rooms.isEmpty) await fetchWaitingRooms();

    double minDistance = double.infinity;
    String? nearestRoomId;

    for (var room in _rooms) {
      final roomLat = room['latitude'] as double;
      final roomLng = room['longitude'] as double;
      final distance = calculateDistance(clientLat, clientLng, roomLat, roomLng);

      if (distance < minDistance) {
        minDistance = distance;
        nearestRoomId = room['id'] as String;
      }
    }

    debugPrint('Nearest room: $nearestRoomId (${minDistance.toStringAsFixed(2)} km away)');
    return nearestRoomId;
  }

  Future<void> _syncLocalToRemote() async {
    final unsynced = await _localDb.getUnsyncedClients();
    for (var client in unsynced) {
      try {
        final remoteClient = Map<String, dynamic>.from(client)
          ..remove('is_synced');
        await _supabase.from('clients').upsert(remoteClient);
        await _localDb.markClientAsSynced(client['id'] as String);
        debugPrint('Successfully synced client: ${client['name']}');
      } catch (e) {
        debugPrint('Sync failed for ${client['id']}: $e');
      }
    }

    // Refresh UI
    if (_currentRoomId != null) {
      final refreshedClients = await _localDb.getClients();
      _clients = List<Map<String, dynamic>>.from(
        refreshedClients.where((c) => c['waiting_room_id'] == _currentRoomId),
      );
      notifyListeners();
    }
  }

  Future<void> addClient(String name) async {
    final position = await _geoService.getCurrentPosition();
    final clientLat = position?.latitude ?? 0.0;
    final clientLng = position?.longitude ?? 0.0;

    // Find nearest room
    final roomId = await _findNearestRoom(clientLat, clientLng);

    if (roomId == null) {
      debugPrint('No room found to assign client');
      return;
    }

    final newClient = {
      'id': const Uuid().v4(),
      'name': name,
      'lat': clientLat,
      'lng': clientLng,
      'waiting_room_id': roomId,
      'created_at': DateTime.now().toIso8601String(),
      'is_synced': 0,
    };

    // Save locally
    await _localDb.insertClientLocally(newClient);

    // Update UI if adding to current room
    if (roomId == _currentRoomId) {
      _clients.add(newClient);
      _clients.sort((a, b) => a['created_at'].compareTo(b['created_at']));
      notifyListeners();
    }

    // Sync to Supabase
    unawaited(_syncLocalToRemote());
  }

  Future<void> removeClient(String id) async {
    try {
      _clients.removeWhere((c) => c['id'] == id);
      notifyListeners();

      await _supabase.from('clients').delete().eq('id', id);
      await _localDb.deleteClient(id);
    } catch (e) {
      debugPrint('removeClient error: $e');
      if (_currentRoomId != null) {
        final refreshedClients = await _localDb.getClients();
        _clients = List<Map<String, dynamic>>.from(
          refreshedClients.where((c) => c['waiting_room_id'] == _currentRoomId),
        );
        notifyListeners();
      }
    }
  }

  Map<String, dynamic>? nextClient() {
    if (_clients.isEmpty) return null;

    final next = _clients.removeAt(0);
    notifyListeners();

    removeClient(next['id'] as String);
    return next;
  }

  void subscribeToRoom(String roomId) {
    _subscription?.unsubscribe();

    _subscription = _supabase
        .channel('public:clients:waiting_room_id=eq.$roomId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'clients',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'waiting_room_id',
            value: roomId,
          ),
          callback: (payload) {
            debugPrint('Real-time event: ${payload.eventType}');
            _handleRealtimeEvent(payload);
          },
        )
        .subscribe();

    debugPrint('Subscribed to room: $roomId');
  }

  void _handleRealtimeEvent(PostgresChangePayload payload) {
    switch (payload.eventType) {
      case PostgresChangeEvent.insert:
        final newClient = payload.newRecord;
        if (!_clients.any((c) => c['id'] == newClient['id'])) {
          _clients.add(newClient);
          _clients.sort((a, b) => a['created_at'].compareTo(b['created_at']));
          notifyListeners();

          _localDb.insertClientLocally({
            ...newClient,
            'is_synced': 1,
          });
        }
        break;

      case PostgresChangeEvent.delete:
        final oldRecord = payload.oldRecord;
        _clients.removeWhere((c) => c['id'] == oldRecord['id']);
        notifyListeners();
        _localDb.deleteClient(oldRecord['id'] as String);
        break;

      case PostgresChangeEvent.update:
        final updatedClient = payload.newRecord;
        final index = _clients.indexWhere((c) => c['id'] == updatedClient['id']);
        if (index != -1) {
          _clients[index] = updatedClient;
          notifyListeners();

          _localDb.insertClientLocally({
            ...updatedClient,
            'is_synced': 1,
          });
        }
        break;

      default:
        break;
    }
  }

  @override
  void dispose() {
    _connectivityService?.removeListener(_onConnectivityChanged);
    _subscription?.unsubscribe();
    _localDb.close();
    super.dispose();
  }
}