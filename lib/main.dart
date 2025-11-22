import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:waiting_room_app/queue_provider.dart';
import 'package:waiting_room_app/connectivity_service.dart';
import 'package:waiting_room_app/room_list_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Supabase.initialize(
    url: 'https://oigosuipigmzzrswynaa.supabase.co',
    anonKey:
        'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Im9pZ29zdWlwaWdtenpyc3d5bmFhIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NTkxNjk0NTgsImV4cCI6MjA3NDc0NTQ1OH0.MjCmNFd5RSNwIoCJaxCYUWlAxtOSyVCFHCfycKqiV38',
  );

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => ConnectivityService()),
        ChangeNotifierProxyProvider<ConnectivityService, QueueProvider>(
          create: (context) => QueueProvider(
            connectivityService: context.read<ConnectivityService>(),
          )..initialize(),
          update: (context, connectivity, previous) =>
              previous ?? QueueProvider(connectivityService: connectivity),
        ),
      ],
      child: const WaitingRoomApp(),
    ),
  );
}

class WaitingRoomApp extends StatelessWidget {
  const WaitingRoomApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Waiting Room',
      theme: ThemeData(primarySwatch: Colors.blue),
      home: const RoomListScreen(), // Changed from WaitingRoomScreen
    );
  }
}

class WaitingRoomScreen extends StatefulWidget {
  final String roomId;
  final String roomName;

  const WaitingRoomScreen({
    super.key,
    required this.roomId,
    required this.roomName,
  });

  @override
  State<WaitingRoomScreen> createState() => _WaitingRoomScreenState();
}

class _WaitingRoomScreenState extends State<WaitingRoomScreen> {
  final TextEditingController _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      context.read<QueueProvider>().loadQueueForRoom(widget.roomId);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _addClient() {
    final name = _controller.text.trim();
    if (name.isNotEmpty) {
      context.read<QueueProvider>().addClient(name);
      _controller.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final connectivityService = context.watch<ConnectivityService>();

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.roomName),
        centerTitle: true,
      ),
      body: Column(
        children: [
          // Offline Banner
          if (!connectivityService.isOnline)
            Container(
              padding: const EdgeInsets.all(8),
              color: Colors.red[800],
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.cloud_off, color: Colors.white, size: 16),
                  SizedBox(width: 8),
                  Text(
                    'Offline Mode - Data will sync when connected.',
                    style: TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ],
              ),
            ),

          // Main Content
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                children: [
                  // Input Field
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _controller,
                          decoration: const InputDecoration(
                            hintText: 'Enter name',
                            border: OutlineInputBorder(),
                          ),
                          onSubmitted: (_) => _addClient(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: _addClient,
                        child: const Text('Add'),
                      ),
                    ],
                  ),

                  const SizedBox(height: 20),

                  // Queue List
                  Expanded(
                    child: Consumer<QueueProvider>(
                      builder: (context, provider, _) {
                        if (provider.clients.isEmpty) {
                          return const Center(
                            child: Text('No one in queue yet...'),
                          );
                        }

                        return ListView.builder(
                          itemCount: provider.clients.length,
                          itemBuilder: (context, index) {
                            final client = provider.clients[index];
                            return Card(
                              margin: const EdgeInsets.symmetric(vertical: 4),
                              child: ListTile(
                                leading: CircleAvatar(
                                  child: Text('${index + 1}'),
                                ),
                                title: Text(
                                  client['name'] ?? 'Unknown',
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                ),
                                subtitle: Text(
                                  client['lat'] == null
                                      ? '📍 Location not captured'
                                      : '📍 ${client['lat']?.toStringAsFixed(4)}, ${client['lng']?.toStringAsFixed(4)}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.grey,
                                  ),
                                ),
                                trailing: IconButton(
                                  icon: const Icon(Icons.delete, color: Colors.red),
                                  onPressed: () {
                                    context
                                        .read<QueueProvider>()
                                        .removeClient(client['id'] as String);
                                  },
                                ),
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),

                  const SizedBox(height: 20),

                  // Next Button
                  ElevatedButton.icon(
                    onPressed: () {
                      final next = context.read<QueueProvider>().nextClient();
                      if (next != null) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Called: ${next['name']}'),
                            duration: const Duration(seconds: 2),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.arrow_forward),
                    label: const Text('Next Client'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 32,
                        vertical: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}