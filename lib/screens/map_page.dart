import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';

import '../services/supabase_service.dart';
import 'bucket_list_page.dart';

class MapPage extends StatefulWidget {
  final String? currentUserId; // ← Nullable for guest mode
  final Map<String, dynamic>? initialDestination;
  final bool autoStartNavigation;

  const MapPage({
    super.key,
    this.currentUserId,
    this.initialDestination,
    this.autoStartNavigation = false,
  });

  @override
  State<MapPage> createState() => _MapPageState();
}

class _MapPageState extends State<MapPage> {
  final MapController _mapController = MapController();
  double _currentZoom = 11.0;
  LatLng? _currentPosition;
  bool _isDriving = true;
  bool _isLoading = true;
  bool _isNavigating = false;
  bool _followUser = true;

  List<Map<String, dynamic>> _destinations = [];
  List<Map<String, dynamic>> _nearbyDestinations = [];

  List<LatLng> _routePoints = [];
  Map<String, dynamic>? _currentDestination;
  List<String> _navigationSteps = [];
  int _currentStepIndex = 0;
  double _remainingDistanceKm = 0.0;

  List<LatLng> _previewRoutePoints = [];
  bool _showPreviewRoute = false;

  String? _navigationStartedDestinationId;

  StreamSubscription<Position>? _positionStream;
  Timer? _followTimer;

  final supabase = Supabase.instance.client;
  final _service = SupabaseService();

  static final LatLngBounds _phBounds = LatLngBounds(
    LatLng(4.5, 116.0),
    LatLng(21.5, 127.0),
  );

  @override
  void initState() {
    super.initState();
    _loadDestinations();
    _loadPreviewRoute();
    _startLiveLocation();

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _mapController.fitCamera(
        CameraFit.bounds(
          bounds: _phBounds,
          padding: const EdgeInsets.all(80),
        ),
      );

      if (widget.initialDestination != null) {
        final dest = widget.initialDestination!;
        final destId = dest['id']?.toString() ?? '';

        if (destId.isNotEmpty) {
          setState(() {
            _navigationStartedDestinationId = destId;
          });
        }

        final lat = double.tryParse(dest['latitude']?.toString() ?? '0') ?? 0.0;
        final lng =
            double.tryParse(dest['longitude']?.toString() ?? '0') ?? 0.0;

        if (lat != 0.0 && lng != 0.0) {
          final destPoint = LatLng(lat, lng);

          if (_currentPosition == null) {
            await Future.delayed(const Duration(milliseconds: 800));
          }

          if (_currentPosition != null) {
            final distanceKm = Geolocator.distanceBetween(
                  _currentPosition!.latitude,
                  _currentPosition!.longitude,
                  lat,
                  lng,
                ) /
                1000;

            double targetZoom = 11.0;
            if (distanceKm < 5)
              targetZoom = 15.0;
            else if (distanceKm < 20)
              targetZoom = 13.0;
            else if (distanceKm < 60)
              targetZoom = 11.0;
            else if (distanceKm < 150)
              targetZoom = 9.5;
            else
              targetZoom = 8.0;

            _mapController.move(destPoint, targetZoom);

            if (widget.autoStartNavigation) {
              _mapController.fitCamera(
                CameraFit.bounds(
                  bounds:
                      LatLngBounds.fromPoints([_currentPosition!, destPoint]),
                  padding: const EdgeInsets.all(100),
                ),
              );
            }
          } else {
            _mapController.move(LatLng(lat, lng), 10.0);
          }
        }

        if (widget.autoStartNavigation && _currentPosition != null) {
          Future.delayed(const Duration(milliseconds: 1400), () {
            if (mounted) _startInAppNavigation(dest);
          });
        }
      }
    });
  }

  @override
  void dispose() {
    _positionStream?.cancel();
    _followTimer?.cancel();
    super.dispose();
  }

  void _showLoginRequired(String action) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text("Sign in to continue"),
        content: Text(
          "To $action you need to be logged in.\n\n"
          "Sign in or create an account to save places, mark visited spots, "
          "and track your personal travel history in GeoRoute.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("Cancel"),
          ),
          ElevatedButton.icon(
            icon: const Icon(Icons.login),
            label: const Text("Sign In"),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1565FF),
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.pushNamed(context, '/login');
            },
          ),
        ],
      ),
    );
  }

  Future<bool> _isDestinationVisited(String destinationId) async {
    if (widget.currentUserId == null) return false;

    try {
      final result = await supabase
          .from('travel_history')
          .select('id')
          .eq('user_id', widget.currentUserId!)
          .eq('destination_id', destinationId)
          .maybeSingle();

      return result != null;
    } catch (e) {
      debugPrint('Error checking visited status: $e');
      return false;
    }
  }

  Future<void> _loadDestinations() async {
    try {
      final dests = await _service.getDestinations();
      if (mounted) {
        setState(() {
          _destinations = dests
              .map((d) => {
                    ...d,
                    'location': LatLng(
                      double.tryParse(d['latitude']?.toString() ?? '0') ?? 0,
                      double.tryParse(d['longitude']?.toString() ?? '0') ?? 0,
                    ),
                  })
              .where((d) =>
                  d['location'] != null &&
                  (d['location'] as LatLng).latitude != 0)
              .toList();

          _updateNearby();
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('Destinations load error: $e');
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to load places: $e')),
        );
      }
    }
  }

  Future<void> _loadPreviewRoute() async {
    if (widget.currentUserId == null) return;

    try {
      final plan = await _service.getTripPlan(widget.currentUserId!);
      if (plan.isEmpty || !mounted) return;

      List<LatLng> points = [];
      for (var dest in plan) {
        final lat = double.tryParse(dest['latitude']?.toString() ?? '0') ?? 0.0;
        final lng =
            double.tryParse(dest['longitude']?.toString() ?? '0') ?? 0.0;
        if (lat == 0 || lng == 0) continue;
        points.add(LatLng(lat, lng));
      }

      if (mounted && points.length > 1) {
        setState(() {
          _previewRoutePoints = points;
          _showPreviewRoute = true;
        });

        _mapController.fitCamera(
          CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(points),
            padding: const EdgeInsets.all(80),
          ),
        );
      }
    } catch (e) {
      debugPrint('Preview route error: $e');
    }
  }

  void _startLiveLocation() async {
    LocationPermission perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }

    if (perm == LocationPermission.whileInUse ||
        perm == LocationPermission.always) {
      final pos = await Geolocator.getCurrentPosition();
      if (mounted) {
        setState(() {
          _currentPosition = LatLng(pos.latitude, pos.longitude);
          _mapController.move(_currentPosition!, _currentZoom);
        });
      }

      _positionStream = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 15,
        ),
      ).listen((Position pos) {
        if (mounted) {
          setState(() {
            _currentPosition = LatLng(pos.latitude, pos.longitude);
            if (_followUser) {
              _mapController.move(_currentPosition!, _currentZoom);
            }
            _updateNearby();

            if (_isNavigating && _currentDestination != null) {
              _updateRemainingDistance();
            }
          });
        }
      });
    }
  }

  void _updateNearby() {
    if (_currentPosition == null || _destinations.isEmpty) {
      setState(() => _nearbyDestinations = _destinations);
      return;
    }

    const maxKm = 50.0;
    final nearby = <Map<String, dynamic>>[];

    for (var dest in _destinations) {
      final loc = dest['location'] as LatLng;
      final distKm = Geolocator.distanceBetween(
            _currentPosition!.latitude,
            _currentPosition!.longitude,
            loc.latitude,
            loc.longitude,
          ) /
          1000;

      if (distKm <= maxKm) {
        dest['calculated_distance'] = '${distKm.toStringAsFixed(1)} km';
        nearby.add(dest);
      }
    }

    setState(() => _nearbyDestinations = nearby);
  }

  Future<void> _startInAppNavigation(Map<String, dynamic> dest) async {
    if (_currentPosition == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Waiting for location...")),
      );
      return;
    }

    final double destLat =
        double.tryParse(dest['latitude']?.toString() ?? '0') ?? 0.0;
    final double destLng =
        double.tryParse(dest['longitude']?.toString() ?? '0') ?? 0.0;

    if (destLat == 0.0 || destLng == 0.0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Invalid destination coordinates")),
      );
      return;
    }

    final straightDistance = Geolocator.distanceBetween(
          _currentPosition!.latitude,
          _currentPosition!.longitude,
          destLat,
          destLng,
        ) /
        1000;

    if (straightDistance > 120) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text("Long Distance Route"),
          content: Text(
            "This destination is ~${straightDistance.toStringAsFixed(0)} km away.\n\n"
            "Route may take longer to load or fail.\nContinue anyway?",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text("Cancel"),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text("Start"),
            ),
          ],
        ),
      );

      if (confirmed != true) return;
    }

    setState(() {
      _isNavigating = true;
      _currentDestination = dest;
      _routePoints = [];
      _navigationSteps = [];
      _currentStepIndex = 0;
      _remainingDistanceKm = 0.0;
    });

    final profile = _isDriving ? 'driving-car' : 'foot-walking';

    final uri = Uri(
      scheme: 'https',
      host: 'api.openrouteservice.org',
      path: '/v2/directions/$profile',
      queryParameters: {
        'api_key':
            'eyJvcmciOiI1YjNjZTM1OTc4NTExMTAwMDFjZjYyNDgiLCJpZCI6Ijc1YzBhNWIzNDM5OTRjNzc4ZmMzN2YwN2M1OGE3NmJhIiwiaCI6Im11cm11cjY0In0=',
        'start': '${_currentPosition!.longitude},${_currentPosition!.latitude}',
        'end': '$destLng,$destLat',
        'instructions': 'true',
        'overview': 'full',
        'geometries': 'geojson',
      },
    );

    try {
      final response = await http.get(uri);

      if (response.statusCode != 200) {
        throw Exception('Route request failed: ${response.statusCode}');
      }

      final data = json.decode(response.body);

      if (data['features'] == null || data['features'].isEmpty) {
        throw Exception('No route found');
      }

      final coords =
          data['features'][0]['geometry']['coordinates'] as List<dynamic>;
      final routePoints =
          coords.map((c) => LatLng(c[1] as double, c[0] as double)).toList();

      final stepsData = data['features'][0]['properties']['segments']?[0]
          ?['steps'] as List<dynamic>?;
      final steps = stepsData
              ?.map((s) => s['instruction']?.toString() ?? '')
              .where((s) => s.isNotEmpty)
              .toList() ??
          [];

      final totalDistMeters =
          data['features'][0]['properties']['summary']?['distance'] as num?;
      final totalDistKm = (totalDistMeters ?? 0) / 1000;

      if (mounted) {
        setState(() {
          _routePoints = routePoints;
          _navigationSteps = steps;
          _remainingDistanceKm = totalDistKm;
        });

        _mapController.fitCamera(
          CameraFit.bounds(
            bounds:
                LatLngBounds.fromPoints([...routePoints, _currentPosition!]),
            padding: const EdgeInsets.all(100),
          ),
        );

        final directDistanceKm = Geolocator.distanceBetween(
              _currentPosition!.latitude,
              _currentPosition!.longitude,
              destLat,
              destLng,
            ) /
            1000;

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              directDistanceKm > 50
                  ? "Long route started to ${dest['name']} • ${directDistanceKm.toStringAsFixed(0)} km away"
                  : "Route to ${dest['name']} loaded (${totalDistKm.toStringAsFixed(1)} km)",
            ),
            duration: const Duration(seconds: 5),
          ),
        );
      }
    } catch (e) {
      debugPrint('Navigation error: $e');
      if (mounted) {
        setState(() => _isNavigating = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                "Couldn't load route: $e\n(approx ${straightDistance.toStringAsFixed(0)} km)"),
            duration: const Duration(seconds: 6),
          ),
        );
      }
    }
  }

  void _stopNavigation() {
    setState(() {
      _isNavigating = false;
      _routePoints = [];
      _navigationSteps = [];
      _currentDestination = null;
      _currentStepIndex = 0;
      _remainingDistanceKm = 0.0;
      _followUser = false;
    });
  }

  void _updateRemainingDistance() {
    if (_currentDestination == null || _routePoints.isEmpty) return;

    double total = 0.0;
    for (int i = 1; i < _routePoints.length; i++) {
      total += Geolocator.distanceBetween(
            _routePoints[i - 1].latitude,
            _routePoints[i - 1].longitude,
            _routePoints[i].latitude,
            _routePoints[i].longitude,
          ) /
          1000;
    }
    setState(() => _remainingDistanceKm = total);
  }

  void _toggleFollowUser() {
    setState(() => _followUser = !_followUser);

    if (_followUser && _currentPosition != null) {
      _mapController.move(_currentPosition!, _currentZoom);
    }
  }

  Color _getCategoryColor(String? type) {
    final t = type?.toLowerCase() ?? '';
    if (t.contains('beach')) return Colors.blue;
    if (t.contains('waterfall')) return Colors.cyan;
    if (t.contains('mountain')) return Colors.brown;
    return Colors.grey[700]!;
  }

  IconData _getCategoryIcon(String? type) {
    final t = type?.toLowerCase() ?? '';
    if (t.contains('beach')) return Icons.beach_access;
    if (t.contains('waterfall')) return Icons.water_drop;
    if (t.contains('mountain')) return Icons.terrain;
    return Icons.location_on;
  }

  void _showLocationDetails(BuildContext context, Map<String, dynamic> data) {
    final bool isLoggedIn = widget.currentUserId != null;
    final String destId = data['id']?.toString() ?? 'unknown';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return FutureBuilder<bool>(
          future: _isDestinationVisited(destId),
          builder: (context, snapshot) {
            final bool isVisited = snapshot.data ?? false;
            final bool isChecking =
                snapshot.connectionState == ConnectionState.waiting;

            return Container(
              height: MediaQuery.of(ctx).size.height * 0.85,
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(25),
                  topRight: Radius.circular(25),
                ),
              ),
              child: Column(
                children: [
                  Stack(
                    children: [
                      Container(
                        height: 250,
                        decoration: BoxDecoration(
                          borderRadius: const BorderRadius.only(
                            topLeft: Radius.circular(25),
                            topRight: Radius.circular(25),
                          ),
                          image: DecorationImage(
                            image: NetworkImage(
                              data['image_url'] ??
                                  'https://via.placeholder.com/800x400',
                            ),
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                      Positioned(
                        top: 20,
                        left: 20,
                        child: CircleAvatar(
                          backgroundColor: Colors.white,
                          child: IconButton(
                            icon: const Icon(
                              Icons.arrow_back,
                              color: Colors.black,
                            ),
                            onPressed: () => Navigator.pop(ctx),
                          ),
                        ),
                      ),
                    ],
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            data['name'] ?? 'Place',
                            style: const TextStyle(
                                fontSize: 26, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: _getCategoryColor(data['type'])
                                  .withOpacity(0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              data['type'] ?? 'Destination',
                              style: TextStyle(
                                color: _getCategoryColor(data['type']),
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          const SizedBox(height: 20),
                          Row(
                            children: [
                              _buildInfoRow(
                                  Icons.location_on_outlined,
                                  data['calculated_distance'] ??
                                      data['distance'] ??
                                      'N/A'),
                              const SizedBox(width: 24),
                              _buildInfoRow(
                                  Icons.access_time, data['time'] ?? 'N/A'),
                            ],
                          ),
                          const SizedBox(height: 24),
                          const Text('About',
                              style: TextStyle(
                                  fontSize: 18, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 8),
                          Text(
                            data['description'] ?? 'No description available.',
                            style:
                                TextStyle(color: Colors.grey[700], height: 1.5),
                          ),
                          const SizedBox(height: 24),
                          const Text('Accommodation',
                              style: TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 8),
                          Text(
                            data['accommodation'] ?? 'Nearby options available',
                            style: TextStyle(color: Colors.grey[700]),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border:
                          Border(top: BorderSide(color: Colors.grey.shade200)),
                    ),
                    child: Row(
                      children: [
                        _buildAction(
                          Icons.favorite_border,
                          'Pin',
                          Colors.blue.shade50,
                          Colors.blue,
                          () {
                            if (!isLoggedIn) {
                              _showLoginRequired(
                                  "pin this place to your bucket list");
                              return;
                            }
                            Navigator.pop(context);
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) => BucketListPage(
                                  initialLocation: data,
                                  currentUserId: widget.currentUserId!,
                                ),
                              ),
                            );
                          },
                        ),
                        const SizedBox(width: 12),

                        // ─── Improved Visited Button ───────────────────────────────
                        _buildVisitedButton(
                          isChecking: isChecking,
                          isVisited: isVisited,
                          onMarkVisited: () async {
                            if (isVisited) return;

                            if (!isLoggedIn) {
                              _showLoginRequired("mark this place as visited");
                              return;
                            }

                            final user = supabase.auth.currentUser;
                            if (user == null) return;

                            try {
                              await _service.addToHistory(
                                userId: user.id,
                                destinationId: destId,
                                destinationName:
                                    data['name'] ?? 'Unknown Place',
                                imageUrl: data['image_url'] ??
                                    'https://via.placeholder.com/400x225',
                                category: data['type'] ??
                                    data['category'] ??
                                    'Unknown',
                              );

                              if (ctx.mounted) {
                                Navigator.pop(ctx);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                        'Marked as visited! Added to your travel history.'),
                                    backgroundColor: Colors.green,
                                  ),
                                );
                              }
                            } catch (e) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Error: $e')),
                              );
                            }
                          },
                        ),

                        const SizedBox(width: 12),
                        Expanded(
                          child: ElevatedButton.icon(
                            icon: const Icon(Icons.navigation,
                                color: Colors.white),
                            label: const Text('Start Navigation',
                                style: TextStyle(color: Colors.white)),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF4527A0),
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(15)),
                            ),
                            onPressed: () {
                              Navigator.pop(context);
                              _startInAppNavigation(data);
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildVisitedButton({
    required bool isChecking,
    required bool isVisited,
    required VoidCallback onMarkVisited,
  }) {
    if (isChecking) {
      return Container(
        width: 70,
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: Colors.grey.shade100,
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Column(
          children: [
            SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            SizedBox(height: 4),
            Text('Checking...',
                style: TextStyle(fontSize: 11, color: Colors.grey)),
          ],
        ),
      );
    }

    return GestureDetector(
      onTap: isVisited ? null : onMarkVisited,
      child: Container(
        width: 74,
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: isVisited ? Colors.green.shade50 : Colors.green.shade50,
          borderRadius: BorderRadius.circular(12),
          border: isVisited
              ? Border.all(color: Colors.green.shade300, width: 1.5)
              : null,
        ),
        child: Column(
          children: [
            Icon(
              isVisited ? Icons.check_circle : Icons.check_circle_outline,
              color: isVisited ? Colors.green.shade700 : Colors.green.shade600,
              size: 22,
            ),
            const SizedBox(height: 4),
            Text(
              isVisited ? 'Visited' : 'Visit',
              style: TextStyle(
                color:
                    isVisited ? Colors.green.shade700 : Colors.green.shade700,
                fontSize: 12,
                fontWeight: isVisited ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAction(
      IconData icon, String label, Color bg, Color color, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 70,
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration:
            BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
        child: Column(
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 4),
            Text(label,
                style: TextStyle(
                    color: color, fontSize: 12, fontWeight: FontWeight.bold)),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoRow(IconData icon, String text) {
    return Row(
      children: [
        Icon(icon, size: 18, color: Colors.blue),
        const SizedBox(width: 8),
        Text(text,
            style: const TextStyle(
                fontWeight: FontWeight.w500, color: Colors.grey)),
      ],
    );
  }

  List<Marker> _buildMarkers() {
    final markers = <Marker>[];

    for (var dest in _nearbyDestinations) {
      final destId = dest['id']?.toString() ?? '';
      final isTarget = destId == _navigationStartedDestinationId;

      final color =
          isTarget ? Colors.redAccent : _getCategoryColor(dest['type']);
      final size = isTarget ? 52.0 : 40.0;

      markers.add(
        Marker(
          point: dest['location'],
          width: size + 20,
          height: size + 20,
          child: GestureDetector(
            onTap: () => _showLocationDetails(context, dest),
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (isTarget)
                  AnimatedOpacity(
                    opacity: 0.6,
                    duration: const Duration(milliseconds: 1200),
                    child: Container(
                      width: size * 2.0,
                      height: size * 2.0,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.red.withOpacity(0.35),
                      ),
                    ),
                  ),
                Icon(
                  _getCategoryIcon(dest['type']),
                  color: isTarget ? Colors.redAccent : color,
                  size: size,
                  shadows: isTarget
                      ? [
                          Shadow(
                            color: Colors.black45,
                            blurRadius: 6,
                            offset: const Offset(2, 2),
                          ),
                        ]
                      : null,
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_currentPosition != null) {
      markers.add(
        Marker(
          point: _currentPosition!,
          width: 70,
          height: 70,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: const Color(0xFF1565FF).withOpacity(0.3),
                  shape: BoxShape.circle,
                ),
              ),
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: const Color(0xFF1565FF),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 5),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black45,
                      blurRadius: 8,
                      offset: Offset(0, 3),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return markers;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Explore Map',
                          style: TextStyle(
                              fontSize: 24, fontWeight: FontWeight.bold)),
                      Icon(Icons.explore,
                          color: Theme.of(context).primaryColor),
                    ],
                  ),
                ),
                _buildModeToggle(),
                Expanded(
                  child: FlutterMap(
                    mapController: _mapController,
                    options: MapOptions(
                      initialCenter: const LatLng(8.48, 124.65),
                      initialZoom: _currentZoom,
                      minZoom: 7.0,
                      maxZoom: 18.0,
                      onPositionChanged: (position, hasGesture) {
                        if (!hasGesture) return;

                        final double? zoom = position.zoom;
                        final LatLng? center = position.center;

                        if (zoom! < 5.5 || zoom > 17.0) {
                          _mapController.move(center!, zoom.clamp(5.5, 17.0));
                        }

                        if (!_phBounds.contains(center!)) {
                          _mapController.move(
                              _phBounds.center, zoom.clamp(8.0, 14.0));
                        }

                        if (mounted) {
                          setState(() => _currentZoom = zoom);
                        }
                      },
                    ),
                    children: [
                      TileLayer(
                        urlTemplate:
                            'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',
                        subdomains: const ['a', 'b', 'c'],
                        userAgentPackageName: 'com.georoute.app',
                      ),
                      if (_showPreviewRoute && _previewRoutePoints.isNotEmpty)
                        PolylineLayer(
                          polylines: [
                            Polyline(
                              points: _previewRoutePoints,
                              color: Colors.blue.withOpacity(0.5),
                              strokeWidth: 4,
                            ),
                          ],
                        ),
                      if (_isNavigating && _routePoints.isNotEmpty)
                        PolylineLayer(
                          polylines: [
                            Polyline(
                              points: _routePoints,
                              color: Colors.blue[700]!,
                              strokeWidth: 6,
                              borderColor: Colors.blue[900]!,
                              borderStrokeWidth: 2.5,
                            ),
                          ],
                        ),
                      MarkerLayer(markers: _buildMarkers()),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.all(16),
                  color: Colors.white,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 12,
                            height: 12,
                            decoration: const BoxDecoration(
                                color: Colors.blue, shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 8),
                          const Text('Your Location',
                              style: TextStyle(fontWeight: FontWeight.w500)),
                        ],
                      ),
                      Text('${_nearbyDestinations.length} nearby places',
                          style: const TextStyle(color: Colors.grey)),
                    ],
                  ),
                ),
              ],
            ),
            if (_isNavigating)
              Positioned(
                top: 80,
                left: 16,
                right: 16,
                child: Material(
                  elevation: 6,
                  borderRadius: BorderRadius.circular(16),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                _navigationSteps.isNotEmpty
                                    ? _navigationSteps[_currentStepIndex]
                                    : 'Follow the route',
                                style: const TextStyle(
                                    fontSize: 15, fontWeight: FontWeight.bold),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.close,
                                  color: Colors.red, size: 28),
                              onPressed: _stopNavigation,
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'To ${_currentDestination?['name'] ?? 'destination'} • ${_remainingDistanceKm.toStringAsFixed(1)} km left • ~${(_remainingDistanceKm / (_isDriving ? 40 : 5) * 60).toStringAsFixed(0)} min',
                          style:
                              TextStyle(color: Colors.grey[700], fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (_isNavigating)
              Positioned(
                bottom: 100,
                right: 16,
                child: FloatingActionButton(
                  mini: true,
                  backgroundColor:
                      _followUser ? Colors.green : Colors.grey[700],
                  child: Icon(_followUser
                      ? Icons.my_location
                      : Icons.location_searching),
                  onPressed: _toggleFollowUser,
                ),
              ),
            if (_isLoading) const Center(child: CircularProgressIndicator()),
          ],
        ),
      ),
    );
  }

  Widget _buildModeToggle() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: SegmentedButton<bool>(
        segments: const [
          ButtonSegment(value: true, label: Text('Driving')),
          ButtonSegment(value: false, label: Text('Walking')),
        ],
        selected: {_isDriving},
        onSelectionChanged: (newSelection) {
          setState(() => _isDriving = newSelection.first);
        },
      ),
    );
  }
}
