import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'home_page.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Supabase.initialize(
    url: 'https://xrecadjyvgjuskjdxbbo.supabase.co',
    anonKey:
        'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InhyZWNhZGp5dmdqdXNramR4YmJvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NzAyOTU0MzUsImV4cCI6MjA4NTg3MTQzNX0.pLqBvF9Jq3s3MddVs97oguax0Wq74Y8i18aT8MSk83M',
  );

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'GeoRoute',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        primaryColor: const Color.fromARGB(255, 63, 51, 229),
        scaffoldBackgroundColor: Colors.white,
      ),
      home: const OnboardingPage(),
      routes: {
        '/login': (context) =>
            const Scaffold(body: Center(child: Text("Login Page"))),
      },
    );
  }
}

class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key});

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage>
    with SingleTickerProviderStateMixin {
  int _currentPage = 0;
  late Timer _timer;
  List<Map<String, dynamic>> _slides = [];
  bool _isLoading = true;

  // Animation controller for subtle zoom/pan
  late AnimationController _animationController;
  late Animation<double> _scaleAnimation;

  // Low-res fallback images
  final List<String> _fallbackImages = [
    'https://images.unsplash.com/photo-1551882547-ff40c63fe5fa?w=400&q=80',
    'https://images.unsplash.com/photo-1506905925346-21bda4d32df4?w=400&q=80',
    'https://images.unsplash.com/photo-1519681393784-d120267933ba?w=400&q=80',
    'https://images.unsplash.com/photo-1507525428034-b723cf961d3e?w=400&q=80',
    'https://images.unsplash.com/photo-1518098268026-4e266b1f3d3e?w=400&q=80',
  ];

  @override
  void initState() {
    super.initState();

    // Subtle zoom animation (1.0 → 1.05 → 1.0)
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    )..repeat(reverse: true);

    _scaleAnimation = Tween<double>(begin: 1.0, end: 1.05).animate(
      CurvedAnimation(parent: _animationController, curve: Curves.easeInOut),
    );

    _fetchOnboardingSlides();
    _startAutoSlide();
  }

  void _startAutoSlide() {
    _timer = Timer.periodic(const Duration(seconds: 4), (timer) {
      if (mounted && _slides.isNotEmpty) {
        setState(() {
          _currentPage = (_currentPage + 1) % _slides.length;
        });
      }
    });
  }

  void _restartAutoSlide() {
    _timer.cancel();
    _startAutoSlide();
  }

  Future<void> _fetchOnboardingSlides() async {
    try {
      final response = await Supabase.instance.client
          .from('onboarding_slides')
          .select()
          .eq('is_active', true)
          .order('slide_order', ascending: true)
          .timeout(const Duration(seconds: 6));

      if (mounted) {
        setState(() {
          _slides = List<Map<String, dynamic>>.from(response);
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('Onboarding fetch failed: $e');
      if (mounted) {
        setState(() {
          _slides = _fallbackImages
              .asMap()
              .entries
              .map((e) => {'slide_order': e.key + 1, 'image_url': e.value})
              .toList();
          _isLoading = false;
        });
      }
    }
  }

  String _getImageUrl(int page) {
    final slide =
        _slides.isNotEmpty && page < _slides.length ? _slides[page] : null;
    String url = (slide?['image_url'] as String?) ??
        _fallbackImages[page % _fallbackImages.length];
    return url
        .replaceAll(RegExp(r'w=\d+'), 'w=400')
        .replaceAll(RegExp(r'q=\d+'), 'q=75');
  }

  @override
  void dispose() {
    _timer.cancel();
    _animationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const Color deepBlue = Color.fromARGB(255, 37, 26, 192);
    const Color vibrantBlue = Color.fromARGB(255, 63, 51, 229);

    if (_isLoading) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(child: CircularProgressIndicator(color: Colors.white70)),
      );
    }

    final currentImage = _getImageUrl(_currentPage);

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onHorizontalDragEnd: (details) {
          if (details.primaryVelocity == null) return;
          if (details.primaryVelocity! > 300 && _currentPage > 0) {
            setState(() => _currentPage--);
            _restartAutoSlide();
          } else if (details.primaryVelocity! < -300 &&
              _currentPage < _slides.length - 1) {
            setState(() => _currentPage++);
            _restartAutoSlide();
          }
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Background with smooth scale animation
            ScaleTransition(
              scale: _scaleAnimation,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 1800),
                curve: Curves.easeInOutCubic,
                opacity: 1.0,
                child: Image.network(
                  currentImage,
                  fit: BoxFit.cover,
                  cacheWidth: 400,
                  cacheHeight: 800,
                  loadingBuilder: (context, child, loadingProgress) {
                    if (loadingProgress == null) return child;
                    return Container(
                      color: Colors.black,
                      child: const Center(
                          child:
                              CircularProgressIndicator(color: Colors.white54)),
                    );
                  },
                  errorBuilder: (_, __, ___) => Container(
                    color: Colors.black,
                    child: const Center(
                        child: Icon(Icons.image_not_supported,
                            color: Colors.white54, size: 80)),
                  ),
                  color: Colors.black.withOpacity(0.25),
                  colorBlendMode: BlendMode.darken,
                ),
              ),
            ),

            SafeArea(
              child: Column(
                children: [
                  const SizedBox(height: 60),

                  // Logo
                  SizedBox(
                    height: 140,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Text(
                          'Georoute',
                          style: GoogleFonts.caveat(
                            textStyle: const TextStyle(
                              color: Colors.white,
                              fontSize: 85,
                              fontWeight: FontWeight.bold,
                              letterSpacing: -1.5,
                            ),
                          ),
                        ),
                        Positioned(
                          right: 75,
                          top: 10,
                          child: Transform.rotate(
                            angle: -0.2,
                            child: const Icon(
                              Icons.airplanemode_active,
                              color: Colors.white,
                              size: 34,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const Spacer(),

                  // Explore Button
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 90),
                    child: Container(
                      width: double.infinity,
                      height: 58,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        gradient: const LinearGradient(
                          colors: [vibrantBlue, deepBlue],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: deepBlue.withOpacity(0.4),
                            blurRadius: 20,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: ElevatedButton(
                        onPressed: () {
                          Navigator.pushReplacement(
                            context,
                            MaterialPageRoute(
                              builder: (context) =>
                                  HomePage(currentUserId: null),
                            ),
                          );
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.transparent,
                          shadowColor: Colors.transparent,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                        ),
                        child: const Text(
                          'Explore Now',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 19,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 40),

                  // Branding
                  Column(
                    children: [
                      Text(
                        'amazing',
                        style: TextStyle(
                          color: Colors.white.withOpacity(0.7),
                          fontSize: 12,
                          letterSpacing: 1.5,
                        ),
                      ),
                      const Text(
                        'MISAMIS ORIENTAL',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w300,
                          letterSpacing: 4,
                        ),
                      ),
                      const SizedBox(height: 4),
                      CustomPaint(
                        size: const Size(40, 10),
                        painter: SmilePainter(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 30),

                  // Smooth dot indicators
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(
                      _slides.length,
                      (index) => AnimatedContainer(
                        duration: const Duration(milliseconds: 800),
                        curve: Curves.easeInOut,
                        margin: const EdgeInsets.symmetric(horizontal: 6),
                        width: _currentPage == index ? 16 : 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: _currentPage == index
                              ? vibrantBlue
                              : Colors.white38,
                          borderRadius: BorderRadius.circular(4),
                          boxShadow: _currentPage == index
                              ? [
                                  BoxShadow(
                                      color: vibrantBlue.withOpacity(0.7),
                                      blurRadius: 12,
                                      spreadRadius: 2)
                                ]
                              : [],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SmilePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    var paint = Paint()
      ..color = Colors.white.withOpacity(0.8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    var path = Path();
    path.moveTo(0, 0);
    path.quadraticBezierTo(size.width / 2, size.height * 1.5, size.width, 0);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(CustomPainter oldDelegate) => false;
}
