import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:waiting_room_app/queue_provider.dart';
import 'package:waiting_room_app/main.dart';

class RoomListScreen extends StatefulWidget {
  const RoomListScreen({super.key});

  @override
  State<RoomListScreen> createState() => _RoomListScreenState();
}

class _RoomListScreenState extends State<RoomListScreen> {
  @override
  void initState() {
    super.initState();
    // Fetch rooms when screen loads
    Future.microtask(() {
      context.read<QueueProvider>().fetchWaitingRooms();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Select Waiting Room'),
        centerTitle: true,
      ),
      body: Consumer<QueueProvider>(
        builder: (context, provider, _) {
          if (provider.rooms.isEmpty) {
            return const Center(
              child: CircularProgressIndicator(),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: provider.rooms.length,
            itemBuilder: (context, index) {
              final room = provider.rooms[index];
              return Card(
                margin: const EdgeInsets.only(bottom: 12),
                child: ListTile(
                  leading: const CircleAvatar(
                    child: Icon(Icons.location_on),
                  ),
                  title: Text(
                    room['name'] ?? 'Unknown Room',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Text(
                    '📍 ${room['latitude']?.toStringAsFixed(4)}, ${room['longitude']?.toStringAsFixed(4)}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: const Icon(Icons.arrow_forward_ios),
                  onTap: () {
                    // Navigate to waiting room screen with this room
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => WaitingRoomScreen(
                          roomId: room['id'] as String,
                          roomName: room['name'] as String,
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          );
        },
      ),
    );
  }
}