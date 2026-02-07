import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() {
  runApp(const PhoneTagApp());
}

class PhoneTagApp extends StatelessWidget {
  const PhoneTagApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(),
      home: const TeamSelectScreen(),
    );
  }
}

enum Team { red, blue }

class TeamSelectScreen extends StatelessWidget {
  const TeamSelectScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Text(
                'Choose Your Team',
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 40),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.red,
                  minimumSize: const Size(200, 60),
                ),
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const GameScreen(team: Team.red),
                    ),
                  );
                },
                child: const Text('RED TEAM'),
              ),
              const SizedBox(height: 20),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blue,
                  minimumSize: const Size(200, 60),
                ),
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const GameScreen(team: Team.blue),
                    ),
                  );
                },
                child: const Text('BLUE TEAM'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class GameScreen extends StatefulWidget {
  final Team team;

  const GameScreen({super.key, required this.team});

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> {
  int hp = 100;
  bool eliminated = false;
  bool coolingDown = false;
  static const MethodChannel _channel = MethodChannel('phone_tag/light');

  @override
  void initState() {
    super.initState();
    if (Platform.isIOS) {
      _channel.invokeMethod('startCamera');
    }

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onHit') {
        debugPrint('HIT RECEIVED FROM CAMERA');
        takeHit();
      }
    });
  }

  void takeHit() {
    if (eliminated) return;

    setState(() {
      hp -= 20;
      if (hp <= 0) {
        hp = 0;
        eliminated = true;
      }
    });
  }

  void respawn() {
    setState(() {
      hp = 100;
      eliminated = false;
      coolingDown = false;
    });
  }

  void shoot() async {
    if (eliminated || coolingDown) return;

    debugPrint('SHOOT fired by ${widget.team}');

    try {
      await _channel.invokeMethod('shoot');
    } catch (e) {
      debugPrint('Native shoot call failed: $e');
    }

    setState(() {
      coolingDown = true;
    });

    Timer(const Duration(seconds: 1), () {
      if (!mounted) return;
      setState(() {
        coolingDown = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final Color teamColor = widget.team == Team.red ? Colors.red : Colors.blue;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // HP BAR
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Text(
                    eliminated
                        ? 'ELIMINATED'
                        : coolingDown
                        ? 'COOLDOWN'
                        : 'HP: $hp',
                    style: TextStyle(
                      fontSize: 20,
                      color: eliminated
                          ? Colors.red
                          : coolingDown
                          ? Colors.orange
                          : Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: hp / 100,
                    backgroundColor: Colors.grey.shade800,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      hp > 30 ? Colors.green : Colors.red,
                    ),
                  ),
                ],
              ),
            ),

            const Spacer(),

            // SHOOT BUTTON
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: eliminated || coolingDown
                    ? Colors.grey
                    : teamColor,
                minimumSize: const Size(200, 200),
                shape: const CircleBorder(),
              ),
              onPressed: eliminated || coolingDown ? null : shoot,
              child: const Text(
                'SHOOT',
                style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold),
              ),
            ),

            const SizedBox(height: 20),

            // HIT / RESPAWN BUTTON
            eliminated
                ? ElevatedButton(
                    onPressed: respawn,
                    child: const Text('RESPAWN'),
                  )
                : ElevatedButton(
                    onPressed: takeHit,
                    child: const Text('SIMULATE HIT'),
                  ),

            const SizedBox(height: 40),
          ],
        ),
      ),
    );
  }
}
