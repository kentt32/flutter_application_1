// changeable password + avatar support
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';
import 'package:path/path.dart' as p;

import '../services/supabase_service.dart';
import 'home_page.dart'; // if needed

Future<bool> isConnected() async {
  try {
    final result = await Connectivity().checkConnectivity();
    return result != ConnectivityResult.none;
  } catch (_) {
    return false;
  }
}

class ProfilePage extends StatefulWidget {
  final String? currentUserId;

  const ProfilePage({Key? key, this.currentUserId}) : super(key: key);

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final SupabaseService _service = SupabaseService();
  final supabase = Supabase.instance.client;
  final ImagePicker _picker = ImagePicker();
  final _uuid = const Uuid();

  String _userName = 'Loading...';
  String _userEmail = 'Loading...';
  int _visitedCount = 0;
  bool _isLoading = true;
  bool _isUploading = false;

  String? _avatarUrl;

  @override
  void initState() {
    super.initState();

    if (widget.currentUserId == null) {
      setState(() {
        _userName = 'Guest';
        _userEmail = 'Not logged in';
        _visitedCount = 0;
        _isLoading = false;
      });
    } else {
      _loadProfile();
    }
  }

  Future<void> _loadProfile() async {
    if (widget.currentUserId == null || !mounted) return;

    setState(() => _isLoading = true);

    try {
      final user = supabase.auth.currentUser;
      if (user == null) {
        setState(() {
          _userName = 'Not logged in';
          _userEmail = 'Guest mode';
          _isLoading = false;
        });
        return;
      }

      print('Loading profile for authenticated user ID: ${user.id}');

      // 1. Ensure profile row exists (create if missing)
      final existing = await supabase
          .from('profiles')
          .select('id')
          .eq('id', user.id)
          .maybeSingle();

      if (existing == null) {
        await supabase.from('profiles').insert({
          'id': user.id,
          'full_name': user.email?.split('@')[0] ?? 'New User',
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
        print('Created new profile row for user ${user.id}');
      }

      // 2. Fetch profile data
      final profile = await supabase
          .from('profiles')
          .select('full_name, avatar_url')
          .eq('id', user.id)
          .maybeSingle()
          .timeout(const Duration(seconds: 8));

      // 3. Count visited places
      final countResult = await supabase
          .from('travel_history')
          .select('count')
          .eq('user_id', user.id)
          .count(CountOption.exact)
          .timeout(const Duration(seconds: 6));

      if (mounted) {
        setState(() {
          _userName =
              profile?['full_name'] ?? user.email?.split('@')[0] ?? 'User';
          _userEmail = user.email ?? 'No email';
          _visitedCount = countResult.count ?? 0;

          final url = profile?['avatar_url'] as String?;
          _avatarUrl = (url != null && url.isNotEmpty) ? url : null;

          print(_avatarUrl == null
              ? 'No avatar_url found in profiles table'
              : 'Avatar URL loaded successfully: $_avatarUrl');

          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('Profile load error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Couldn't load profile right now."),
            backgroundColor: Colors.red,
          ),
        );
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _pickAndUploadAvatar() async {
    if (widget.currentUserId == null) return;

    final currentUser = supabase.auth.currentUser;
    if (currentUser == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Please log in first'), backgroundColor: Colors.red),
      );
      return;
    }

    print('=== DEBUG AVATAR UPLOAD START ===');
    print('Authenticated user ID: ${currentUser.id}');

    final XFile? pickedFile = await showModalBottomSheet<XFile?>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt, color: Color(0xFF1565FF)),
              title: const Text('Take Photo'),
              onTap: () async {
                final file = await _picker.pickImage(
                  source: ImageSource.camera,
                  imageQuality: 85,
                );
                if (ctx.mounted) Navigator.pop(ctx, file);
              },
            ),
            ListTile(
              leading:
                  const Icon(Icons.photo_library, color: Color(0xFF1565FF)),
              title: const Text('Choose from Gallery'),
              onTap: () async {
                final file = await _picker.pickImage(
                  source: ImageSource.gallery,
                  imageQuality: 85,
                );
                if (ctx.mounted) Navigator.pop(ctx, file);
              },
            ),
          ],
        ),
      ),
    );

    if (pickedFile == null) return;

    setState(() => _isUploading = true);

    try {
      final userId = currentUser.id;
      final fileExt = p.extension(pickedFile.path);
      final fileName = '${_uuid.v4()}$fileExt';
      final storagePath = 'avatars/$userId/$fileName';

      await supabase.storage
          .from('avatars')
          .upload(storagePath, File(pickedFile.path));

      final publicUrl =
          supabase.storage.from('avatars').getPublicUrl(storagePath);

      await supabase
          .from('profiles')
          .update({'avatar_url': publicUrl}).eq('id', userId);

      if (mounted) {
        setState(() => _avatarUrl = publicUrl);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Profile picture updated!'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      debugPrint('Avatar upload error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to upload picture: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  void _showChangePasswordDialog() {
    final oldPasswordCtrl = TextEditingController();
    final newPasswordCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();

    bool obscureOld = true;
    bool obscureNew = true;
    bool obscureConfirm = true;

    String? errorMsg;

    showDialog(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text("Change Password"),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (errorMsg != null) ...[
                    Text(errorMsg!, style: const TextStyle(color: Colors.red)),
                    const SizedBox(height: 12),
                  ],
                  TextField(
                    controller: oldPasswordCtrl,
                    obscureText: obscureOld,
                    decoration: InputDecoration(
                      labelText: 'Current Password',
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        icon: Icon(obscureOld
                            ? Icons.visibility_off
                            : Icons.visibility),
                        onPressed: () =>
                            setDialogState(() => obscureOld = !obscureOld),
                      ),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: newPasswordCtrl,
                    obscureText: obscureNew,
                    decoration: InputDecoration(
                      labelText: 'New Password',
                      prefixIcon: const Icon(Icons.lock),
                      suffixIcon: IconButton(
                        icon: Icon(obscureNew
                            ? Icons.visibility_off
                            : Icons.visibility),
                        onPressed: () =>
                            setDialogState(() => obscureNew = !obscureNew),
                      ),
                      border: const OutlineInputBorder(),
                      helperText: 'Minimum 6 characters',
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: confirmCtrl,
                    obscureText: obscureConfirm,
                    decoration: InputDecoration(
                      labelText: 'Confirm New Password',
                      prefixIcon: const Icon(Icons.lock),
                      suffixIcon: IconButton(
                        icon: Icon(obscureConfirm
                            ? Icons.visibility_off
                            : Icons.visibility),
                        onPressed: () => setDialogState(
                            () => obscureConfirm = !obscureConfirm),
                      ),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text("Cancel"),
              ),
              ElevatedButton(
                onPressed: () async {
                  final oldPass = oldPasswordCtrl.text.trim();
                  final newPass = newPasswordCtrl.text.trim();
                  final confirm = confirmCtrl.text.trim();

                  setDialogState(() => errorMsg = null);

                  if (oldPass.isEmpty || newPass.isEmpty || confirm.isEmpty) {
                    setDialogState(() => errorMsg = "All fields are required");
                    return;
                  }

                  if (newPass != confirm) {
                    setDialogState(
                        () => errorMsg = "New passwords do not match");
                    return;
                  }

                  if (newPass.length < 6) {
                    setDialogState(() => errorMsg =
                        "New password must be at least 6 characters");
                    return;
                  }

                  try {
                    final user = supabase.auth.currentUser;
                    if (user == null || user.email == null) {
                      setDialogState(
                          () => errorMsg = "No authenticated user found");
                      return;
                    }

                    // Re-authenticate first
                    await supabase.auth.signInWithPassword(
                      email: user.email!,
                      password: oldPass,
                    );

                    // Then update password
                    await supabase.auth.updateUser(
                      UserAttributes(password: newPass),
                    );

                    if (!dialogContext.mounted) return;
                    Navigator.pop(dialogContext);

                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text("Password changed successfully!"),
                          backgroundColor: Colors.green,
                        ),
                      );
                    }
                  } on AuthException catch (e) {
                    String msg = e.message.toLowerCase();

                    if (msg.contains("invalid login credentials") ||
                        msg.contains("invalid password")) {
                      setDialogState(
                          () => errorMsg = "Current password is incorrect");
                    } else if (msg.contains("weak password")) {
                      setDialogState(
                          () => errorMsg = "New password is too weak");
                    } else {
                      setDialogState(() => errorMsg = "Error: ${e.message}");
                    }
                  } catch (e) {
                    setDialogState(
                        () => errorMsg = "Something went wrong. Try again.");
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green[700],
                ),
                child: const Text("Update Password"),
              ),
            ],
          ),
        );
      },
    ).then((_) {
      oldPasswordCtrl.dispose();
      newPasswordCtrl.dispose();
      confirmCtrl.dispose();
    });
  }

  Future<void> _onRefresh() async {
    await _loadProfile();
  }

  void _showEditProfileDialog() {
    if (widget.currentUserId == null) return;

    final nameController = TextEditingController(text: _userName);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Edit Profile"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameController,
              decoration: const InputDecoration(
                labelText: "Full Name",
                prefixIcon: const Icon(Icons.person),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Avatar support is active!',
              style: TextStyle(color: Colors.green, fontSize: 13),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text("Cancel")),
          ElevatedButton(
            onPressed: () async {
              final newName = nameController.text.trim();
              if (newName.isEmpty || newName == _userName) return;

              try {
                final user = supabase.auth.currentUser;
                await supabase
                    .from('profiles')
                    .update({'full_name': newName}).eq('id', user!.id);

                if (mounted) {
                  setState(() => _userName = newName);
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text("Name updated successfully!"),
                      backgroundColor: Colors.green,
                    ),
                  );
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text("Couldn't update name."),
                      backgroundColor: Colors.red,
                    ),
                  );
                }
              }
            },
            child: const Text("Save"),
          ),
        ],
      ),
    );
  }

  void _handleLogout() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Log Out"),
        content: const Text("Are you sure you want to log out?"),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancel")),
          TextButton(
            onPressed: () async {
              Navigator.pop(context);
              try {
                await supabase.auth.signOut();
                if (mounted) {
                  Navigator.pushNamedAndRemoveUntil(
                      context, '/', (route) => false);
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text("Logout failed."),
                        backgroundColor: Colors.red),
                  );
                }
              }
            },
            child: const Text("Log Out", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.currentUserId == null) {
      return Scaffold(
        backgroundColor: const Color(0xFFF4F7FE),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.person_outline_rounded,
                    size: 100, color: Colors.blueGrey),
                const SizedBox(height: 24),
                const Text(
                  "Welcome, Traveler!",
                  style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF1565FF)),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                const Text(
                  "Sign in to access your profile, view visited places, update name, and upload avatar.",
                  style: TextStyle(fontSize: 16, color: Colors.grey),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 32),
                ElevatedButton.icon(
                  icon: const Icon(Icons.login),
                  label: const Text("Sign In / Register"),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1565FF),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 32, vertical: 16),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () => Navigator.pushNamed(context, '/login'),
                ),
                const SizedBox(height: 16),
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text("Continue as guest")),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF4F7FE),
      body: RefreshIndicator(
        onRefresh: _onRefresh,
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: Column(
                  children: [
                    // Header with avatar
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.only(bottom: 80),
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0xFF1565FF), Color(0xFF651FFF)],
                            ),
                            borderRadius: BorderRadius.only(
                              bottomLeft: Radius.circular(30),
                              bottomRight: Radius.circular(30),
                            ),
                          ),
                          child: SafeArea(
                            child: Padding(
                              padding:
                                  const EdgeInsets.fromLTRB(20, 20, 20, 40),
                              child: Column(
                                children: [
                                  GestureDetector(
                                    onTap: _pickAndUploadAvatar,
                                    child: Stack(
                                      alignment: Alignment.bottomRight,
                                      children: [
                                        CircleAvatar(
                                          radius: 50,
                                          backgroundColor: Colors.white,
                                          child: _isUploading
                                              ? const SizedBox(
                                                  width: 40,
                                                  height: 40,
                                                  child:
                                                      CircularProgressIndicator(
                                                          strokeWidth: 3),
                                                )
                                              : _avatarUrl != null
                                                  ? ClipOval(
                                                      child: Image.network(
                                                        _avatarUrl!,
                                                        width: 94,
                                                        height: 94,
                                                        fit: BoxFit.cover,
                                                        loadingBuilder: (context,
                                                            child,
                                                            loadingProgress) {
                                                          if (loadingProgress ==
                                                              null)
                                                            return child;
                                                          return const CircularProgressIndicator();
                                                        },
                                                        errorBuilder: (context,
                                                            error, stackTrace) {
                                                          return const Icon(
                                                              Icons.person,
                                                              size: 60,
                                                              color: Color(
                                                                  0xFF651FFF));
                                                        },
                                                      ),
                                                    )
                                                  : const Icon(Icons.person,
                                                      size: 60,
                                                      color: Color(0xFF651FFF)),
                                        ),
                                        Positioned(
                                          bottom: 0,
                                          right: 0,
                                          child: Container(
                                            padding: const EdgeInsets.all(6),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFF1565FF),
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                  color: Colors.white,
                                                  width: 2),
                                            ),
                                            child: const Icon(Icons.camera_alt,
                                                color: Colors.white, size: 18),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    _userName,
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 22,
                                        fontWeight: FontWeight.bold),
                                  ),
                                  Text(
                                    _userEmail,
                                    style: const TextStyle(
                                        color: Colors.white70, fontSize: 14),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),

                        // Floating stats card
                        Positioned(
                          bottom: -40,
                          left: 20,
                          right: 20,
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 20),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(20),
                              boxShadow: [
                                BoxShadow(
                                    color: Colors.black.withOpacity(0.1),
                                    blurRadius: 20,
                                    offset: const Offset(0, 10)),
                              ],
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [
                                _buildStatItem(Icons.location_on_outlined,
                                    '$_visitedCount', 'Visited', Colors.blue),
                                Container(
                                    width: 1,
                                    height: 40,
                                    color: Colors.grey[200]),
                                _buildStatItem(Icons.favorite_border, '5',
                                    'Favorites', const Color(0xFF651FFF)),
                                Container(
                                    width: 1,
                                    height: 40,
                                    color: Colors.grey[200]),
                                _buildStatItem(Icons.verified_outlined, '3',
                                    'Badges', Colors.green),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 70),

                    // Main content
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Column(
                        children: [
                          // Stats section
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(20),
                            margin: const EdgeInsets.only(bottom: 20),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(20),
                              boxShadow: [
                                BoxShadow(
                                    color: Colors.grey.withOpacity(0.05),
                                    blurRadius: 10,
                                    offset: const Offset(0, 4)),
                              ],
                            ),
                            child: Column(
                              children: [
                                const Text(
                                  'Your Stats',
                                  style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF1B2559)),
                                ),
                                const SizedBox(height: 16),
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceEvenly,
                                  children: [
                                    _buildStatItem(
                                        Icons.location_on,
                                        '$_visitedCount',
                                        'Visited',
                                        Colors.blue),
                                    _buildStatItem(Icons.favorite_border, '5',
                                        'Favorites', const Color(0xFF651FFF)),
                                    _buildStatItem(Icons.verified, '3',
                                        'Badges', Colors.green),
                                  ],
                                ),
                              ],
                            ),
                          ),

                          // Travel Preferences section (placeholder)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(20),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(20),
                              boxShadow: [
                                BoxShadow(
                                    color: Colors.grey.withOpacity(0.05),
                                    blurRadius: 10,
                                    offset: const Offset(0, 4)),
                              ],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: const [
                                    Icon(Icons.favorite_border,
                                        color: Color(0xFF5E35B1)),
                                    SizedBox(width: 8),
                                    Text(
                                      'Travel Preferences',
                                      style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.bold,
                                          color: Color(0xFF1B2559)),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 15),
                                const Wrap(
                                  spacing: 10,
                                  runSpacing: 10,
                                  children: [
                                    Chip(
                                        label: Text('Beach'),
                                        backgroundColor: Color(0xFFEDE7F6)),
                                    Chip(
                                        label: Text('Mountain'),
                                        backgroundColor: Color(0xFFEDE7F6)),
                                    Chip(
                                        label: Text('Waterfall'),
                                        backgroundColor: Color(0xFFEDE7F6)),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 20),

                          // Settings list
                          Container(
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(20),
                              boxShadow: [
                                BoxShadow(
                                    color: Colors.grey.withOpacity(0.05),
                                    blurRadius: 10,
                                    offset: const Offset(0, 4)),
                              ],
                            ),
                            child: Column(
                              children: [
                                Padding(
                                  padding: const EdgeInsets.all(20),
                                  child: Row(
                                    children: const [
                                      Icon(Icons.settings_outlined,
                                          color: Color(0xFF5E35B1)),
                                      SizedBox(width: 8),
                                      Text(
                                        'Settings',
                                        style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.bold,
                                            color: Color(0xFF1B2559)),
                                      ),
                                    ],
                                  ),
                                ),
                                const Divider(height: 1),
                                _buildSettingsItem(
                                  Icons.person_outline,
                                  'Edit Profile',
                                  onTap: _showEditProfileDialog,
                                ),
                                const Divider(height: 1),
                                _buildSettingsItem(
                                  Icons.password,
                                  'Change Password',
                                  onTap: _showChangePasswordDialog,
                                ),
                                const Divider(height: 1),
                                _buildSettingsItem(
                                  Icons.favorite_border,
                                  'Manage Preferences',
                                  onTap: () {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                          content: Text(
                                              'Preferences feature coming soon!')),
                                    );
                                  },
                                ),
                                const Divider(height: 1),
                                _buildSettingsItem(
                                  Icons.location_on,
                                  'Location Settings',
                                  onTap: () {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                          content: Text(
                                              'Location settings coming soon!')),
                                    );
                                  },
                                ),
                                const Divider(height: 1),
                                _buildSettingsItem(
                                  Icons.logout,
                                  'Log Out',
                                  onTap: _handleLogout,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 40),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildStatItem(
      IconData icon, String value, String label, Color color) {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
              color: color.withOpacity(0.1), shape: BoxShape.circle),
          child: Icon(icon, color: color, size: 20),
        ),
        const SizedBox(height: 6),
        Text(value,
            style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 16,
                color: Color(0xFF1B2559))),
        Text(label, style: TextStyle(color: Colors.grey[500], fontSize: 11)),
      ],
    );
  }

  Widget _buildSettingsItem(IconData icon, String title,
      {required VoidCallback onTap}) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration:
            BoxDecoration(color: Colors.grey[100], shape: BoxShape.circle),
        child: Icon(icon, color: Colors.grey[700], size: 20),
      ),
      title: Text(title,
          style: TextStyle(
              color: Colors.grey[800],
              fontWeight: FontWeight.w600,
              fontSize: 15)),
      trailing:
          Icon(Icons.arrow_forward_ios, size: 14, color: Colors.grey[400]),
      onTap: onTap,
    );
  }
}
