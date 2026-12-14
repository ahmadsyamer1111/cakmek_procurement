import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'screens/auth_screen.dart';
import 'screens/home_screen.dart';
import 'utils/code_generator.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Supabase.initialize(
    url: 'https://ilxbqamicgasztmrscqt.supabase.co',
    anonKey: 'sb_publishable_JSmLLojXJxgjH6vq9dtmLg_DOOsYLex',
  );

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Hamza - Procurement & Expense Control System',
      locale: const Locale('en', 'US'),
      supportedLocales: const [Locale('en', 'US')],
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1E3A8A)),
        useMaterial3: true,
      ),
      home: const _AuthGate(),
    );
  }
}

class _AuthGate extends StatelessWidget {
  const _AuthGate();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AuthState>(
      stream: Supabase.instance.client.auth.onAuthStateChange,
      builder: (context, snapshot) {
        final session = snapshot.data?.session ??
            Supabase.instance.client.auth.currentSession;
        if (session != null) {
          return ProfileGate(user: session.user);
        }
        return const AuthScreen();
      },
    );
  }
}

class ProfileGate extends StatefulWidget {
  final User user;

  const ProfileGate({super.key, required this.user});

  @override
  State<ProfileGate> createState() => _ProfileGateState();
}

class _ProfileGateState extends State<ProfileGate> {
  Future<RecordMap>? _profileFuture;

  @override
  void initState() {
    super.initState();
    _profileFuture = _loadOrCreateProfile();
  }

  @override
  void didUpdateWidget(covariant ProfileGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.user.id != widget.user.id) {
      _profileFuture = _loadOrCreateProfile();
    }
  }

  Future<RecordMap> _loadOrCreateProfile() async {
    final supabase = Supabase.instance.client;
    final existing = await supabase
        .from('profiles')
        .select()
        .eq('id', widget.user.id)
        .maybeSingle();

    if (existing != null) {
      return RecordMap.from(existing);
    }

    final meta = widget.user.userMetadata ?? {};
    final fallbackProfile = <String, dynamic>{
      'id': widget.user.id,
      'email': widget.user.email ?? '',
      'full_name': meta['full_name'] ??
          widget.user.email?.split('@').first ??
          'Staff User',
      'role': meta['role'] ?? 'pic',
    };

    try {
      final inserted = await supabase
          .from('profiles')
          .upsert(fallbackProfile)
          .select()
          .single();
      return RecordMap.from(inserted);
    } catch (_) {
      return fallbackProfile;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<RecordMap>(
      future: _profileFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError) {
          return Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Failed to load user profile: ${snapshot.error}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.red),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 12,
                      children: [
                        ElevatedButton(
                          onPressed: () {
                            setState(() {
                              _profileFuture = _loadOrCreateProfile();
                            });
                          },
                          child: const Text('Retry'),
                        ),
                        OutlinedButton(
                          onPressed: () =>
                              Supabase.instance.client.auth.signOut(),
                          child: const Text('Sign Out'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        final profile = snapshot.data!;
        return HomeScreen(currentUserProfile: profile);
      },
    );
  }
}