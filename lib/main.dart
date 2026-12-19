import 'dart:convert';
import 'dart:async';
import 'dart:io' show Platform, File;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mime/mime.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_compress/video_compress.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Colegio INEM Soledad',
      theme: ThemeData(
        primarySwatch: Colors.green,
        scaffoldBackgroundColor: Colors.white,
        textTheme: const TextTheme(
          bodyMedium: TextStyle(color: Colors.black),
          headlineSmall:
              TextStyle(color: Colors.black, fontWeight: FontWeight.bold),
        ),
      ),
      home: const LoginScreen(),
      debugShowCheckedModeBanner: false,
    );
  }
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  _LoginScreenState createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  String? _errorMessage;
  bool _isLoading = false;
  bool _isAutoLoginAttempted = false;
  final Connectivity _connectivity = Connectivity();

  @override
  void initState() {
    super.initState();
    _checkConnectionAndLoadCredentials();
  }

  Future<void> _checkConnectionAndLoadCredentials() async {
    try {
      final connectivityResult = await _connectivity.checkConnectivity();
      if (connectivityResult == ConnectivityResult.none) {
        if (mounted) {
          setState(() {
            _errorMessage =
                "No hay conexión a internet. Conéctate e intenta nuevamente.";
          });
        }
        return;
      }
      await _loadCachedCredentials();
    } catch (e) {
      // Ignorar
    }
  }

  Future<void> _loadCachedCredentials() async {
    if (_isAutoLoginAttempted) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedUser = prefs.getString('cached_username');
      final cachedPass = prefs.getString('cached_password');
      if (cachedUser != null && cachedPass != null) {
        setState(() {
          _usernameController.text = cachedUser;
          _passwordController.text = cachedPass;
        });
        _isAutoLoginAttempted = true;
        Future.delayed(const Duration(seconds: 1), () {
          if (mounted && _usernameController.text.isNotEmpty) {
            _login(isAutoLogin: true);
          }
        });
      }
    } catch (e) {
      _isAutoLoginAttempted = true;
    }
  }

  Future<void> _cacheCredentials(String username, String password) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('cached_username', username);
      await prefs.setString('cached_password', password);
    } catch (e) {
      // Ignorar
    }
  }

  Future<void> _clearCachedCredentials() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('cached_username');
      await prefs.remove('cached_password');
    } catch (e) {
      // Ignorar
    }
  }

  Future<void> _login({bool isAutoLogin = false}) async {
    final connectivityResult = await _connectivity.checkConnectivity();
    if (connectivityResult == ConnectivityResult.none) {
      setState(() {
        _errorMessage =
            "No hay conexión a internet. Conéctate e intenta nuevamente.";
        _isLoading = false;
      });
      return;
    }

    if (_usernameController.text.isEmpty || _passwordController.text.isEmpty) {
      setState(() {
        _errorMessage = "Por favor, completa todos los campos";
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final timeoutDuration = isAutoLogin
        ? const Duration(seconds: 8)
        : (!kIsWeb && (Platform.isAndroid || Platform.isIOS))
            ? const Duration(seconds: 15)
            : const Duration(seconds: 25);

    try {
      final response = await http
          .post(
            Uri.parse("https://inem-proxy-api.onrender.com/api/login.php"),
            headers: {
              "Content-Type": "application/json",
              "Accept": "application/json",
              "Connection": "close",
            },
            body: jsonEncode({
              "username": _usernameController.text.trim(),
              "password": _passwordController.text,
            }),
          )
          .timeout(timeoutDuration);

      http.Client().close();

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data["success"] == true && data["token"] != null) {
          if (!isAutoLogin) {
            await _cacheCredentials(
                _usernameController.text.trim(), _passwordController.text);
          }
          if (!mounted) return;
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (context) => HomeScreen(token: data["token"]),
            ),
          );
        } else {
          if (isAutoLogin) {
            await _clearCachedCredentials();
            setState(() {
              _usernameController.clear();
              _passwordController.clear();
            });
          }
          final errorMsg =
              data["error"]?.toString() ?? "Credenciales inválidas";
          if (errorMsg.toLowerCase().contains("token") ||
              errorMsg.toLowerCase().contains("sesión") ||
              errorMsg.toLowerCase().contains("expired")) {
            await _clearCachedCredentials();
          }
          setState(() {
            _errorMessage = errorMsg;
          });
        }
      } else if (response.statusCode == 401) {
        await _clearCachedCredentials();
        setState(() {
          _errorMessage = "Credenciales inválidas o sesión expirada";
          _usernameController.clear();
          _passwordController.clear();
        });
      } else {
        setState(() {
          _errorMessage = "Error del servidor (${response.statusCode})";
        });
      }
    } on TimeoutException {
      if (isAutoLogin) {
        setState(() => _errorMessage = null);
      } else {
        setState(() =>
            _errorMessage = "Tiempo de espera agotado. Verifica tu conexión.");
      }
    } on http.ClientException catch (e) {
      setState(() => _errorMessage = "Error de conexión: ${e.message}");
    } catch (e) {
      setState(
          () => _errorMessage = "Error: ${e.toString().split('\n').first}");
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _useDifferentAccount() async {
    await _clearCachedCredentials();
    setState(() {
      _usernameController.clear();
      _passwordController.clear();
      _errorMessage = null;
      _isAutoLoginAttempted = false;
    });
  }

  Future<void> _retryConnection() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    await Future.delayed(const Duration(milliseconds: 500));
    await _checkConnectionAndLoadCredentials();
    if (mounted) setState(() => _isLoading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text(
              "INEM Soledad",
              style: TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF008000)),
            ),
            const SizedBox(height: 20),
            if (_errorMessage != null && _errorMessage!.contains("conexión"))
              Card(
                color: Colors.orange[50],
                child: Padding(
                  padding: const EdgeInsets.all(8.0),
                  child: Row(
                    children: [
                      const Icon(Icons.wifi_off, color: Colors.orange),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          style: const TextStyle(color: Colors.orange),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.refresh, color: Colors.green),
                        onPressed: _retryConnection,
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 10),
            TextField(
              controller: _usernameController,
              decoration: InputDecoration(
                labelText: "Usuario",
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                filled: true,
                fillColor: const Color(0xFFFFC107).withOpacity(0.2),
                prefixIcon: const Icon(Icons.person, color: Colors.green),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _passwordController,
              obscureText: true,
              decoration: InputDecoration(
                labelText: "Contraseña",
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                filled: true,
                fillColor: const Color(0xFFFFC107).withOpacity(0.2),
                prefixIcon: const Icon(Icons.lock, color: Colors.green),
              ),
            ),
            const SizedBox(height: 20),
            if (_isLoading)
              Column(
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 10),
                  const Text("Conectando...",
                      style: TextStyle(color: Colors.grey)),
                  if (!kIsWeb && (Platform.isAndroid || Platform.isIOS))
                    const Padding(
                      padding: EdgeInsets.all(8.0),
                      child: Text(
                        "Si tarda mucho, intenta reiniciar la app",
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                        textAlign: TextAlign.center,
                      ),
                    ),
                ],
              )
            else
              ElevatedButton(
                onPressed: () => _login(isAutoLogin: false),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF008000),
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 40, vertical: 15),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                  elevation: 5,
                ),
                child: const Text(
                  "Iniciar Sesión",
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
            if (_usernameController.text.isNotEmpty)
              TextButton(
                onPressed: _useDifferentAccount,
                child: Text(
                  "¿No eres ${_usernameController.text}? Usar otra cuenta",
                  style: const TextStyle(color: Colors.blue, fontSize: 14),
                ),
              ),
            if (_errorMessage != null &&
                !_errorMessage!.contains("conexión") &&
                _errorMessage!.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(top: 15),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.red[50],
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.red[100]!),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline,
                        color: Colors.red, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: const TextStyle(color: Colors.red),
                        textAlign: TextAlign.left,
                      ),
                    ),
                    if (_errorMessage!.contains("inválidas") ||
                        _errorMessage!.contains("Credenciales"))
                      IconButton(
                        icon: const Icon(Icons.refresh,
                            color: Colors.green, size: 20),
                        onPressed: _useDifferentAccount,
                      ),
                  ],
                ),
              ),
            if (!kIsWeb && (Platform.isAndroid || Platform.isIOS))
              const Padding(
                padding: EdgeInsets.only(top: 20),
                child: Column(
                  children: [
                    Divider(),
                    Text("Si tienes problemas para entrar:",
                        style: TextStyle(fontSize: 12, color: Colors.grey)),
                    SizedBox(height: 5),
                    Text("1. Verifica tu conexión a internet",
                        style: TextStyle(fontSize: 11, color: Colors.grey)),
                    Text("2. Cierra completamente la app y vuelve a abrir",
                        style: TextStyle(fontSize: 11, color: Colors.grey)),
                    Text("3. Usa 'Usar otra cuenta' si hay problemas",
                        style: TextStyle(fontSize: 11, color: Colors.grey)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class HomeScreen extends StatefulWidget {
  final String token;
  const HomeScreen({super.key, required this.token});

  @override
  _HomeScreenState createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<dynamic> _content = [];
  bool _isLoading = true;
  String? _errorMessage;
  final PageController _pageController = PageController();
  Timer? _timer;
  Timer? _syncTimer;
  int _currentPage = 0;
  final ImagePicker _picker = ImagePicker();
  bool _isUploadingAviso = false;
  bool _isUploadingHero = false;
  bool _isUploadingMedia = false;
  String _uploadStatusText = '';

  @override
  void initState() {
    super.initState();
    _initializeApp();
  }

  void _initializeApp() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fetchContent();
      _startAutoScroll();
      _startAutoSync();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _syncTimer?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  void _startAutoSync() {
    _syncTimer = Timer.periodic(const Duration(seconds: 20), (timer) {
      if (mounted && !_isLoading) _fetchContent();
    });
  }

  Future<void> _fetchContent() async {
    try {
      final response = await http.get(
        Uri.parse("https://inem-proxy-api.onrender.com/api/api/api.php"),
        headers: {"Authorization": widget.token},
      ).timeout(const Duration(seconds: 20));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is List) {
          setState(() {
            _content = data;
            _isLoading = false;
            _errorMessage = null;
          });
        } else {
          throw Exception("Formato de datos inválido");
        }
      } else {
        throw Exception("Error HTTP: ${response.statusCode}");
      }
    } catch (e) {
      setState(() {
        _errorMessage = "Error al cargar contenido: $e";
        _isLoading = false;
      });
    }
  }

  void _startAutoScroll() {
    _timer = Timer.periodic(const Duration(seconds: 3), (timer) {
      final galleryImgs = _getSectionContent("image")
          .where((item) => item["section"] == "gallery")
          .toList();
      if (galleryImgs.isNotEmpty && mounted && _pageController.hasClients) {
        _currentPage = (_currentPage + 1) % galleryImgs.length;
        _pageController.animateToPage(
          _currentPage,
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeInOut,
        );
      }
    });
  }

  List<dynamic> _getSectionContent(String type) {
    return _content.where((item) => item["content_type"] == type).toList();
  }

  List<dynamic> _getHeroContent() {
    return _content.where((item) => item["section"] == "hero").toList();
  }

  String _normalizeYouTubeUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    final patterns = [
      RegExp(r'youtube\.com\/watch\?(?:.*&)?v=([a-zA-Z0-9_-]{11})'),
      RegExp(r'youtu\.be\/([a-zA-Z0-9_-]{11})'),
      RegExp(r'youtube\.com\/embed\/([a-zA-Z0-9_-]{11})'),
      RegExp(r'youtube\.com\/shorts\/([a-zA-Z0-9_-]{11})'),
      RegExp(r'youtube\.com\/live\/([a-zA-Z0-9_-]{11})'),
    ];
    for (final regex in patterns) {
      final match = regex.firstMatch(trimmed);
      if (match != null && match.group(1) != null) {
        return 'https://www.youtube.com/embed/${match.group(1)}';
      }
    }
    return trimmed;
  }

  Future<File> _prepareVideoForWeb(File originalFile) async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) {
      return originalFile;
    }
    try {
      if (mounted) {
        setState(() => _uploadStatusText = 'Optimizando video para la web...');
      }
      final info = await VideoCompress.compressVideo(
        originalFile.path,
        quality: VideoQuality.MediumQuality,
        deleteOrigin: false,
        includeAudio: true,
      );
      if (info != null && info.file != null && await info.file!.exists()) {
        return info.file!;
      }
    } catch (_) {
      // Si falla la compresión, se sube el archivo original
    }
    return originalFile;
  }

  Future<void> _addContent(String section, String type, String value) async {
    try {
      final response = await http
          .post(
            Uri.parse("https://inem-proxy-api.onrender.com/api/api/api.php"),
            headers: {
              "Content-Type": "application/json",
              "Authorization": widget.token,
            },
            body: jsonEncode({
              "section": section,
              "content_type": type,
              "content_value": value,
            }),
          )
          .timeout(const Duration(seconds: 20));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data["error"] != null) throw Exception(data["error"]);
        _fetchContent();
      } else {
        throw Exception("Error HTTP: ${response.statusCode}");
      }
    } catch (e) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text("Error: $e")));
    }
  }

  // CORRECCIÓN: Windows usa multipart (sin overhead base64), móvil usa base64
  Future<void> _uploadBytes({
    required File file,
    required String section,
    required String contentType,
    required String fileName,
    String? targetFolder,
  }) async {
    final bytes = await file.readAsBytes();
    final bool useMultipart = !kIsWeb && Platform.isWindows;

    if (useMultipart) {
      var request = http.MultipartRequest(
        'POST',
        Uri.parse("https://inem-proxy-api.onrender.com/api/api/api.php"),
      );

      request.fields['section'] = section;
      request.fields['content_type'] = contentType;
      if (targetFolder != null) {
        request.fields['target_folder'] = targetFolder;
      }

      final mimeType = lookupMimeType(file.path) ??
          (contentType == 'image' ? 'image/jpeg' : 'video/mp4');

      request.files.add(http.MultipartFile.fromBytes(
        'file',
        bytes,
        filename: fileName,
        contentType: MediaType.parse(mimeType),
      ));

      request.headers['Authorization'] = widget.token;

      var response = await request.send().timeout(const Duration(seconds: 600));
      final responseBody = await response.stream.bytesToString();

      if (response.statusCode != 200) {
        throw 'Error HTTP: ${response.statusCode} - $responseBody';
      }
      try {
        var data = jsonDecode(responseBody);
        if (data['error'] != null) throw data['error'];
      } catch (_) {
        throw 'Respuesta inválida del servidor: $responseBody';
      }
    } else {
      final response = await http
          .post(
            Uri.parse("https://inem-proxy-api.onrender.com/api/api/api.php"),
            headers: {
              "Content-Type": "application/json",
              "Authorization": widget.token,
            },
            body: jsonEncode({
              "section": section,
              "content_type": contentType,
              if (targetFolder != null) "target_folder": targetFolder,
              "filename": fileName,
              "file_base64": base64Encode(bytes),
            }),
          )
          .timeout(const Duration(seconds: 600));

      if (response.statusCode != 200) {
        throw 'Error HTTP: ${response.statusCode} - ${response.body}';
      }
      try {
        final data = jsonDecode(response.body);
        if (data['error'] != null) throw data['error'];
      } catch (_) {
        throw 'Respuesta inválida del servidor: ${response.body}';
      }
    }
  }

  // CORRECCIÓN: usa _uploadBytes, límite 200MB, timeout 10 min, compresión MP4 en móvil
  Future<void> _uploadFile(bool isImage,
      {String section = 'gallery',
      String? customFileName,
      String? targetFolder}) async {
    final bool isHero = section == 'hero';
    if (isHero && _isUploadingHero) return;
    if (!isHero && _isUploadingMedia) return;

    try {
      final pickedFile = isImage
          ? await _picker.pickImage(source: ImageSource.gallery)
          : await _picker.pickVideo(
              source: ImageSource.gallery,
              maxDuration: const Duration(minutes: 20),
            );

      if (pickedFile == null) return;

      if (mounted) {
        setState(() {
          if (isHero) {
            _isUploadingHero = true;
          } else {
            _isUploadingMedia = true;
          }
          _uploadStatusText =
              isImage ? 'Subiendo imagen...' : 'Preparando video...';
        });
      }

      File file = File(pickedFile.path);
      String fileName = customFileName ?? pickedFile.name;

      if (!isImage) {
        final prepared = await _prepareVideoForWeb(file);
        if (prepared.path != file.path) {
          file = prepared;
          final baseName = fileName.contains('.')
              ? fileName.substring(0, fileName.lastIndexOf('.'))
              : fileName;
          fileName = '$baseName.mp4';
        }
      }

      final fileSize = await file.length();
      final maxSize = isImage ? 10000000 : 200000000; // 10MB imagen / 200MB video

      if (fileSize > maxSize) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  '${isImage ? "Imagen" : "Video"} demasiado grande (máx ${isImage ? "10MB" : "200MB"}) - Tamaño actual: ${(fileSize / 1000000).toStringAsFixed(2)}MB')),
        );
        return;
      }

      if (mounted) {
        setState(() {
          _uploadStatusText =
              isImage ? 'Subiendo imagen...' : 'Subiendo video...';
        });
      }

      final contentType = isImage ? 'image' : 'video';

      await _uploadBytes(
        file: file,
        section: section,
        contentType: contentType,
        fileName: fileName,
        targetFolder: targetFolder,
      );

      await _fetchContent();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                '${isImage ? "Imagen" : "Video"} subido exitosamente${isHero ? " a la portada" : ""}')),
      );
    } catch (e) {
      String msg = e.toString();
      if (msg.contains('FormatException') ||
          msg.contains('Respuesta inválida')) {
        msg =
            'El servidor rechazó el archivo. Posiblemente el proxy tiene límite de ~100MB. Intenta con un video más corto o usa un enlace de YouTube.';
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Error al subir: $msg')));
    } finally {
      if (mounted) {
        setState(() {
          if (isHero) {
            _isUploadingHero = false;
          } else {
            _isUploadingMedia = false;
          }
          _uploadStatusText = '';
        });
      }
    }
  }

  Future<void> _uploadImageFromCamera({String section = 'gallery'}) async {
    final bool isHero = section == 'hero';
    try {
      final pickedFile = await _picker.pickImage(
        source: ImageSource.camera,
        maxWidth: 1920,
        maxHeight: 1080,
        imageQuality: 85,
      );
      if (pickedFile == null) return;

      if (mounted) {
        setState(() {
          if (isHero) {
            _isUploadingHero = true;
          } else {
            _isUploadingMedia = true;
          }
          _uploadStatusText = 'Subiendo foto...';
        });
      }

      final file = File(pickedFile.path);
      final fileSize = await file.length();
      if (fileSize > 10000000) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  'Imagen demasiado grande (máx 10MB) - Tamaño: ${(fileSize / 1000000).toStringAsFixed(2)}MB')),
        );
        return;
      }

      final timestamp = DateTime.now().millisecondsSinceEpoch;

      await _uploadBytes(
        file: file,
        section: section,
        contentType: 'image',
        fileName: '${isHero ? "portada" : "foto"}_$timestamp.jpg',
      );

      await _fetchContent();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                'Foto tomada y subida exitosamente${isHero ? " a la portada" : ""}')),
      );
    } catch (e) {
      String msg = e.toString();
      if (msg.contains('FormatException') ||
          msg.contains('Respuesta inválida')) {
        msg =
            'El servidor rechazó el archivo. Posiblemente supera el límite del proxy.';
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Error al tomar foto: $msg')));
    } finally {
      if (mounted) {
        setState(() {
          if (isHero) {
            _isUploadingHero = false;
          } else {
            _isUploadingMedia = false;
          }
          _uploadStatusText = '';
        });
      }
    }
  }

  // CORRECCIÓN: usa _uploadBytes, límite 200MB y compresión MP4
  Future<void> _uploadVideoFromCamera({String section = 'videos'}) async {
    final bool isHero = section == 'hero';
    try {
      final pickedFile = await _picker.pickVideo(
        source: ImageSource.camera,
        maxDuration: const Duration(minutes: 20),
      );
      if (pickedFile == null) return;

      if (mounted) {
        setState(() {
          if (isHero) {
            _isUploadingHero = true;
          } else {
            _isUploadingMedia = true;
          }
          _uploadStatusText = 'Optimizando video grabado...';
        });
      }

      File file = File(pickedFile.path);
      file = await _prepareVideoForWeb(file);
      final fileSize = await file.length();

      if (fileSize > 200000000) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  'Video demasiado grande (máx 200MB) - Tamaño actual: ${(fileSize / 1000000).toStringAsFixed(2)}MB')),
        );
        return;
      }

      if (mounted) {
        setState(() => _uploadStatusText = 'Subiendo video...');
      }

      final timestamp = DateTime.now().millisecondsSinceEpoch;

      await _uploadBytes(
        file: file,
        section: section,
        contentType: 'video',
        fileName: '${isHero ? "portada_video" : "video"}_$timestamp.mp4',
      );

      await _fetchContent();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                'Video grabado y subido exitosamente${isHero ? " a la portada" : ""}')),
      );
    } catch (e) {
      String msg = e.toString();
      if (msg.contains('FormatException') ||
          msg.contains('Respuesta inválida')) {
        msg =
            'El servidor rechazó el archivo. Posiblemente el proxy tiene límite de ~100MB. Intenta con un video más corto o usa un enlace de YouTube.';
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Error al grabar video: $msg')));
    } finally {
      if (mounted) {
        setState(() {
          if (isHero) {
            _isUploadingHero = false;
          } else {
            _isUploadingMedia = false;
          }
          _uploadStatusText = '';
        });
      }
    }
  }

  Future<void> _uploadImage({String section = 'gallery'}) async =>
      await _uploadFile(true, section: section);
  Future<void> _uploadVideo({String section = 'videos'}) async =>
      await _uploadFile(false, section: section);

  Future<void> _uploadAvisoImage() async {
    if (_isUploadingAviso) return;
    setState(() => _isUploadingAviso = true);

    try {
      final pickedFile = await _picker.pickImage(source: ImageSource.gallery);
      if (pickedFile == null) {
        setState(() => _isUploadingAviso = false);
        return;
      }

      final file = File(pickedFile.path);
      final fileSize = await file.length();
      if (fileSize > 10000000) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Imagen demasiado grande (máx 10MB)')),
        );
        setState(() => _isUploadingAviso = false);
        return;
      }

      final timestamp = DateTime.now().millisecondsSinceEpoch;

      await _uploadBytes(
        file: file,
        section: 'aviso',
        contentType: 'image',
        fileName: 'aviso_$timestamp.jpg',
        targetFolder: 'aviso',
      );

      await _fetchContent();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Aviso subido exitosamente')),
      );
    } catch (e) {
      String msg = e.toString();
      if (msg.contains('FormatException') ||
          msg.contains('Respuesta inválida')) {
        msg = 'El servidor rechazó el archivo.';
      }
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Error al subir aviso: $msg')));
    } finally {
      if (mounted) setState(() => _isUploadingAviso = false);
    }
  }

  void _showImageUploadDialog({String section = 'gallery'}) {
    final bool isHero = section == 'hero';
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(isHero ? "Subir Imagen a Portada" : "Subir Imagen"),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text("¿Cómo deseas subir la imagen?"),
            SizedBox(height: 10),
            Text(
              "Límite: 10MB | Cualquier formato de imagen (JPG, PNG, WEBP, GIF, HEIC, AVIF, etc.)",
              style: TextStyle(fontSize: 12, color: Colors.grey),
              textAlign: TextAlign.center,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _uploadImage(section: section);
            },
            child: const Text("Desde Galería"),
          ),
          if (!kIsWeb && (Platform.isAndroid || Platform.isIOS))
            ElevatedButton(
              onPressed: () {
                Navigator.pop(context);
                _uploadImageFromCamera(section: section);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF008000),
              ),
              child: const Text("Tomar Foto",
                  style: TextStyle(color: Colors.white)),
            ),
        ],
      ),
    );
  }

  void _showVideoUploadDialog({String section = 'videos'}) {
    final bool isHero = section == 'hero';
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(isHero ? "Subir Video a Portada" : "Subir Video Local"),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text("¿Cómo deseas subir el video?"),
            SizedBox(height: 10),
            Text(
              "Límite: 200MB | Hasta 20 min | Cualquier formato (se optimiza automáticamente a MP4 para la web)",
              style: TextStyle(fontSize: 12, color: Colors.grey),
              textAlign: TextAlign.center,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _uploadVideo(section: section);
            },
            child: const Text("Desde Galería"),
          ),
          if (!kIsWeb && (Platform.isAndroid || Platform.isIOS))
            ElevatedButton(
              onPressed: () {
                Navigator.pop(context);
                _uploadVideoFromCamera(section: section);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF008000),
              ),
              child: const Text("Grabar Video",
                  style: TextStyle(color: Colors.white)),
            ),
        ],
      ),
    );
  }

  Future<void> _editContent(
      int id, String section, String type, String value) async {
    try {
      final response = await http
          .put(
            Uri.parse("https://inem-proxy-api.onrender.com/api/api/api.php"),
            headers: {
              "Content-Type": "application/json",
              "Authorization": widget.token,
            },
            body: jsonEncode({"id": id, "content_value": value}),
          )
          .timeout(const Duration(seconds: 20));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data["error"] != null) throw Exception(data["error"]);
        _fetchContent();
      } else {
        throw Exception("Error HTTP: ${response.statusCode}");
      }
    } catch (e) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text("Error al editar: $e")));
    }
  }

  Future<void> _deleteContent(int id) async {
    try {
      final response = await http
          .delete(
            Uri.parse("https://inem-proxy-api.onrender.com/api/api/api.php"),
            headers: {
              "Content-Type": "application/json",
              "Authorization": widget.token,
            },
            body: jsonEncode({"id": id}),
          )
          .timeout(const Duration(seconds: 20));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data["error"] != null) throw Exception(data["error"]);
        _fetchContent();
      } else {
        throw Exception("Error HTTP: ${response.statusCode}");
      }
    } catch (e) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text("Error al eliminar: $e")));
    }
  }

  void _showEditContentDialog(
      int id, String section, String type, String currentValue) {
    final controller = TextEditingController(text: currentValue);
    final bool isLongText = type == "text";
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(isLongText
            ? "Editar Texto (${section == 'social' ? 'Redes Sociales' : 'Banner'})"
            : "Editar Contenido"),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: TextField(
              controller: controller,
              minLines: isLongText ? 5 : 1,
              maxLines: isLongText ? 14 : 3,
              keyboardType:
                  isLongText ? TextInputType.multiline : TextInputType.url,
              decoration: InputDecoration(
                labelText: isLongText ? "Contenido (sin límite)" : "Nuevo Valor",
                border: const OutlineInputBorder(),
                alignLabelWithHint: isLongText,
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancelar")),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF008000),
                foregroundColor: Colors.white),
            onPressed: () {
              final raw = controller.text.trim();
              if (raw.isNotEmpty) {
                final finalValue = type == "video" &&
                        (raw.contains('youtube.com') || raw.contains('youtu.be'))
                    ? _normalizeYouTubeUrl(raw)
                    : raw;
                _editContent(id, section, type, finalValue);
              }
              Navigator.pop(context);
            },
            child: const Text("Guardar"),
          ),
        ],
      ),
    );
  }

  void _addText(String section) {
    final controller = TextEditingController();
    final bool isSocial = section == "social";
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(isSocial
            ? "Agregar Contenido a Redes Sociales"
            : "Agregar Texto al Banner"),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isSocial)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: Text(
                      "Puedes escribir todo el texto que quieras con párrafos; en la web crecerá hacia abajo sin scroll.",
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ),
                TextField(
                  controller: controller,
                  minLines: isSocial ? 6 : 2,
                  maxLines: isSocial ? 14 : 4,
                  keyboardType: TextInputType.multiline,
                  decoration: InputDecoration(
                    labelText: isSocial ? "Escribe tu publicación" : "Texto",
                    border: const OutlineInputBorder(),
                    alignLabelWithHint: true,
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancelar")),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF008000),
                foregroundColor: Colors.white),
            onPressed: () {
              if (controller.text.trim().isNotEmpty) {
                _addContent(section, "text", controller.text.trim());
              }
              Navigator.pop(context);
            },
            child: const Text("Agregar"),
          ),
        ],
      ),
    );
  }

  Future<String> _resolveFacebookShareUrl(String rawUrl) async {
    final normalized = _normalizeExternalUrl(rawUrl);
    final isShareLink = normalized.contains('facebook.com/share/') ||
        normalized.contains('fb.watch/');
    if (!isShareLink) return normalized;

    try {
      final client = http.Client();
      try {
        final req = http.Request('GET', Uri.parse(normalized))
          ..followRedirects = false
          ..headers['User-Agent'] =
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36';
        final streamed = await client.send(req).timeout(const Duration(seconds: 8));
        final location = streamed.headers['location'];
        if (location != null && location.contains('facebook.com/')) {
          final cleanHost = location.replaceFirst(
            RegExp(r'^https?:\/\/(m|mobile|web)\.facebook\.com',
                caseSensitive: false),
            'https://www.facebook.com',
          );
          final videoMatch = RegExp(
                  r'^(https:\/\/www\.facebook\.com\/(?:[^\/]+\/videos\/\d+\/?|reel\/\d+\/?))',
                  caseSensitive: false)
              .firstMatch(cleanHost);
          if (videoMatch != null) return videoMatch.group(1)!;
          final watchMatch = RegExp(
                  r'^(https:\/\/www\.facebook\.com\/watch\/\?v=\d+)',
                  caseSensitive: false)
              .firstMatch(cleanHost);
          if (watchMatch != null) return watchMatch.group(1)!;
          return cleanHost.split('?').first;
        }
      } finally {
        client.close();
      }
    } catch (_) {
      // Si falla en móvil, api.php también lo resolverá en el servidor
    }
    return normalized;
  }

  Future<String> _normalizeVideoUrl(String rawUrl) async {
    final trimmed = rawUrl.trim();
    if (trimmed.contains('facebook.com') || trimmed.contains('fb.watch')) {
      return await _resolveFacebookShareUrl(trimmed);
    }
    return _normalizeYouTubeUrl(trimmed);
  }

  void _addVideo({String section = 'videos'}) {
    final bool isHero = section == 'hero';
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(isHero
            ? "Agregar Video de YouTube o Facebook"
            : "Agregar Video (YouTube / Facebook)"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: controller,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: "URL de YouTube o Facebook",
                hintText: "Ej: https://www.facebook.com/reel/...",
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              "Pega cualquier enlace de YouTube (video o Shorts) o video/Reel público de Facebook (incluso enlaces de Compartir).",
              style: TextStyle(fontSize: 12, color: Colors.grey),
              textAlign: TextAlign.center,
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancelar")),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF008000),
                foregroundColor: Colors.white),
            onPressed: () async {
              final raw = controller.text.trim();
              if (raw.isEmpty) return;
              Navigator.pop(context);
              final normalized = await _normalizeVideoUrl(raw);
              await _addContent(section, "video", normalized);
            },
            child: const Text("Agregar"),
          ),
        ],
      ),
    );
  }

  String _normalizeExternalUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    return 'https://$trimmed';
  }

  Map<String, dynamic>? _getSocialLinkItem(String section) {
    final matches = _content
        .where((item) =>
            item["content_type"] == "link" && item["section"] == section)
        .toList();
    if (matches.isEmpty) return null;
    return Map<String, dynamic>.from(matches.last);
  }

  void _showSocialLinkDialog({
    required String section,
    required String networkName,
    required String hintUrl,
    Map<String, dynamic>? existingItem,
  }) {
    final controller = TextEditingController(
      text: existingItem != null ? existingItem["content_value"].toString() : '',
    );
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(existingItem != null
            ? "Cambiar enlace de $networkName"
            : "Agregar enlace de $networkName"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: controller,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: "URL de $networkName",
                hintText: hintUrl,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              "Este enlace se actualizará automáticamente en el botón de la página web.",
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("Cancelar"),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF008000),
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              final normalized = _normalizeExternalUrl(controller.text);
              if (normalized.isEmpty) return;
              if (existingItem != null) {
                _editContent(
                  int.parse(existingItem["id"].toString()),
                  section,
                  "link",
                  normalized,
                );
              } else {
                _addContent(section, "link", normalized);
              }
              Navigator.pop(context);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                    content:
                        Text("Enlace de $networkName guardado correctamente")),
              );
            },
            child: const Text("Guardar"),
          ),
        ],
      ),
    );
  }

  Future<void> _launchYouTubeUrl(String url) async {
    final uri = Uri.parse(_normalizeExternalUrl(url));
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text("No se pudo abrir: $url")));
    }
  }

  Future<void> _logout() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('cached_username');
      await prefs.remove('cached_password');
    } catch (e) {
      // Ignorar
    }
    Navigator.pushReplacement(
        context, MaterialPageRoute(builder: (context) => const LoginScreen()));
  }

  void _showConfigDialog() {
    final userCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final newPassCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Cambiar Contraseña"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
                controller: userCtrl,
                decoration: const InputDecoration(labelText: "Usuario actual")),
            TextField(
                controller: passCtrl,
                obscureText: true,
                decoration:
                    const InputDecoration(labelText: "Contraseña actual")),
            const Divider(),
            TextField(
                controller: newPassCtrl,
                obscureText: true,
                decoration:
                    const InputDecoration(labelText: "Nueva contraseña")),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancelar")),
          ElevatedButton(
            onPressed: () async {
              if (userCtrl.text.isEmpty ||
                  passCtrl.text.isEmpty ||
                  newPassCtrl.text.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text("Completa todos los campos")));
                return;
              }
              try {
                final response = await http
                    .post(
                      Uri.parse(
                          "https://inem-proxy-api.onrender.com/api/change_credentials.php"),
                      headers: {
                        "Content-Type": "application/json",
                        "Authorization": widget.token,
                      },
                      body: jsonEncode({
                        "current_username": userCtrl.text,
                        "current_password": passCtrl.text,
                        "new_password": newPassCtrl.text,
                      }),
                    )
                    .timeout(const Duration(seconds: 20));

                if (response.statusCode == 200) {
                  final data = jsonDecode(response.body);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                        content: Text(data["success"] == true
                            ? "Contraseña cambiada"
                            : data["error"] ?? "Error")),
                  );
                  if (data["success"] == true) Navigator.pop(context);
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text("Error del servidor")));
                }
              } catch (e) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text("Error: $e")));
              }
            },
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF008000)),
            child: const Text("Cambiar", style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isMobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);

    return Scaffold(
      appBar: AppBar(
        title: const Text("Administración INEM Soledad"),
        backgroundColor: const Color(0xFF008000),
        actions: [
          if (!isMobile) ...[
            IconButton(
              onPressed: _showConfigDialog,
              icon: const Icon(Icons.settings, color: Colors.white),
              tooltip: "Configuración",
            ),
            TextButton(
              onPressed: _logout,
              child: const Text("Cerrar sesión",
                  style: TextStyle(color: Colors.white)),
            ),
          ],
          if (isMobile)
            IconButton(
              onPressed: () => Scaffold.of(context).openDrawer(),
              icon: const Icon(Icons.menu, color: Colors.white),
            ),
        ],
      ),
      drawer: isMobile ? _buildMobileDrawer() : null,
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _errorMessage != null
              ? Center(child: Text(_errorMessage!))
              : SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_isUploadingMedia || _isUploadingHero)
                          Card(
                            color: Colors.green[50],
                            margin: const EdgeInsets.only(bottom: 16),
                            child: Padding(
                              padding: const EdgeInsets.all(14.0),
                              child: Row(
                                children: [
                                  const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2.5,
                                        color: Color(0xFF008000)),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      _uploadStatusText.isNotEmpty
                                          ? _uploadStatusText
                                          : "Subiendo archivo...",
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF008000)),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        _buildHeroSection(),
                        const SizedBox(height: 30),
                        _buildAvisosSection(),
                        const SizedBox(height: 30),
                        _buildTextSection(),
                        const SizedBox(height: 30),
                        _buildSocialLinksSection(),
                        const SizedBox(height: 30),
                        _buildGallerySection(),
                        const SizedBox(height: 30),
                        _buildVideosSection(),
                      ],
                    ),
                  ),
                ),
    );
  }

  Widget _buildMobileDrawer() {
    return Drawer(
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          DrawerHeader(
            decoration: const BoxDecoration(color: Color(0xFF008000)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  "INEM Soledad",
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                Text(
                  "Administración",
                  style: TextStyle(
                      color: Colors.white.withOpacity(0.8), fontSize: 16),
                ),
              ],
            ),
          ),
          ListTile(
            leading: const Icon(Icons.settings, color: Color(0xFF008000)),
            title: const Text("Configuración"),
            onTap: () {
              Navigator.pop(context);
              _showConfigDialog();
            },
          ),
          ListTile(
            leading: const Icon(Icons.logout, color: Colors.red),
            title: const Text("Cerrar Sesión"),
            onTap: _logout,
          ),
        ],
      ),
    );
  }

  Widget _buildHeroSection() {
    final heroItems = _getHeroContent();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text("Portada Principal (Banner Superior)",
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        const Text(
          "Cambia la portada principal de la web por un link de YouTube o Facebook (video/Reel público), un video local o imágenes.",
          style: TextStyle(color: Colors.grey, fontSize: 13),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ElevatedButton.icon(
              onPressed: _isUploadingHero
                  ? null
                  : () => _addVideo(section: 'hero'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFC62828),
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.play_circle_fill, size: 18),
              label: const Text("YouTube / Facebook"),
            ),
            ElevatedButton.icon(
              onPressed: _isUploadingHero
                  ? null
                  : () => _showVideoUploadDialog(section: 'hero'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF008000),
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.video_library, size: 18),
              label: const Text("Subir Video"),
            ),
            ElevatedButton.icon(
              onPressed: _isUploadingHero
                  ? null
                  : () => _showImageUploadDialog(section: 'hero'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF008000),
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.add_photo_alternate, size: 18),
              label: const Text("Subir Imagen"),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (heroItems.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16.0),
              child: Row(
                children: [
                  Icon(Icons.web_asset, size: 36, color: Colors.grey),
                  SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      "Sin portada personalizada. Actualmente se muestran imágenes de la galería como respaldo.",
                      style: TextStyle(fontSize: 13, color: Colors.grey),
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          Column(
            children: heroItems.map((item) {
              final value = item["content_value"].toString();
              final isVideo = item["content_type"] == "video";
              final isYouTube = value.contains("youtube.com") ||
                  value.contains("youtu.be");
              final isFacebook = value.contains("facebook.com") ||
                  value.contains("fb.watch");

              return Card(
                elevation: 4,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
                color: const Color(0xFFFFC107).withValues(alpha: 0.2),
                child: Padding(
                  padding: const EdgeInsets.all(14.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            isFacebook
                                ? Icons.facebook
                                : isYouTube
                                    ? Icons.ondemand_video
                                    : isVideo
                                        ? Icons.videocam
                                        : Icons.image,
                            color: isFacebook
                                ? const Color(0xFF1877F2)
                                : const Color(0xFF008000),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              isFacebook
                                  ? "Portada Facebook (ID: ${item["id"]})"
                                  : isYouTube
                                      ? "Portada YouTube (ID: ${item["id"]})"
                                      : isVideo
                                          ? "Video de Portada (ID: ${item["id"]})"
                                          : "Imagen de Portada (ID: ${item["id"]})",
                              style: const TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (!isVideo)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.network(
                            "https://www.inemsoledad.com.co/$value",
                            height: 160,
                            width: double.infinity,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) =>
                                const SizedBox(
                              height: 100,
                              child: Center(
                                  child: Text("Error al cargar vista previa")),
                            ),
                          ),
                        )
                      else if (isYouTube || isFacebook)
                        GestureDetector(
                          onTap: () => _launchYouTubeUrl(value),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: isFacebook
                                  ? Colors.blue[50]
                                  : Colors.red[50],
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                  color: isFacebook
                                      ? Colors.blue[200]!
                                      : Colors.red[200]!),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  isFacebook
                                      ? Icons.facebook
                                      : Icons.play_arrow,
                                  color: isFacebook
                                      ? const Color(0xFF1877F2)
                                      : Colors.red,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    value,
                                    style: TextStyle(
                                      color: isFacebook
                                          ? const Color(0xFF1877F2)
                                          : Colors.red,
                                      decoration: TextDecoration.underline,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.black87,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.movie, color: Colors.white),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  value,
                                  style: const TextStyle(
                                      color: Colors.white, fontSize: 13),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          if (isYouTube || isFacebook)
                            IconButton(
                              onPressed: () => _showEditContentDialog(
                                  int.parse(item["id"].toString()),
                                  "hero",
                                  "video",
                                  value),
                              icon: const Icon(Icons.edit,
                                  color: Color(0xFF008000)),
                              tooltip: "Editar enlace",
                            ),
                          IconButton(
                            onPressed: () => _deleteContent(
                                int.parse(item["id"].toString())),
                            icon: const Icon(Icons.delete, color: Colors.red),
                            tooltip: "Eliminar de portada",
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
      ],
    );
  }

  Widget _buildAvisosSection() {
    final avisos = _getSectionContent("image")
        .where((item) => item["section"] == "aviso")
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text("Imágenes de Aviso",
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        const Text(
          "Estas imágenes aparecerán automáticamente al inicio de la página web",
          style: TextStyle(color: Colors.grey, fontSize: 14),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text("Gestión de avisos iniciales"),
            ElevatedButton(
              onPressed: _isUploadingAviso ? null : _uploadAvisoImage,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF008000),
                foregroundColor: Colors.white,
              ),
              child: _isUploadingAviso
                  ? const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor:
                                AlwaysStoppedAnimation<Color>(Colors.white),
                          ),
                        ),
                        SizedBox(width: 8),
                        Text("Subiendo..."),
                      ],
                    )
                  : const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.add_photo_alternate),
                        SizedBox(width: 5),
                        Text("Agregar Aviso"),
                      ],
                    ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (avisos.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16.0),
              child: Column(
                children: [
                  Icon(Icons.photo_library, size: 50, color: Colors.grey),
                  SizedBox(height: 10),
                  Text("No hay imágenes de aviso disponibles"),
                  Text("Agrega imágenes que aparecerán al abrir la web",
                      style: TextStyle(fontSize: 12, color: Colors.grey)),
                ],
              ),
            ),
          )
        else
          Column(
            children: avisos
                .map((item) => Card(
                      elevation: 5,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                      color: const Color(0xFFFFC107).withValues(alpha: 0.2),
                      child: Padding(
                        padding: const EdgeInsets.all(16.0),
                        child: Column(
                          children: [
                            Text("Aviso ID: ${item["id"]}",
                                style: const TextStyle(
                                    fontSize: 18, fontWeight: FontWeight.bold)),
                            const SizedBox(height: 10),
                            Container(
                              height: 200,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                color: Colors.grey[100],
                              ),
                              child: Image.network(
                                "https://www.inemsoledad.com.co/${item["content_value"]}",
                                height: 150,
                                fit: BoxFit.contain,
                                errorBuilder: (context, error, stackTrace) =>
                                    const Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(Icons.error,
                                        color: Colors.red, size: 40),
                                    SizedBox(height: 10),
                                    Text("Error al cargar imagen"),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              item["content_value"],
                              style: const TextStyle(
                                  fontSize: 12, color: Colors.grey),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                IconButton(
                                  onPressed: () =>
                                      _deleteContent(int.parse(item["id"])),
                                  icon: const Icon(Icons.delete,
                                      color: Colors.red),
                                  tooltip: "Eliminar aviso",
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ))
                .toList(),
          ),
      ],
    );
  }

  Widget _buildTextSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text("Sección Actual: Banner y Redes Sociales",
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        ..._getSectionContent("text").map((item) => Card(
              elevation: 5,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
              color: const Color(0xFFFFC107).withOpacity(0.2),
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  children: [
                    Text("${item["section"].toUpperCase()} - ID: ${item["id"]}",
                        style: const TextStyle(
                            fontSize: 18, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 10),
                    Text(item["content_value"],
                        style: const TextStyle(fontSize: 16)),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        IconButton(
                          onPressed: () => _showEditContentDialog(
                              int.parse(item["id"]),
                              item["section"],
                              "text",
                              item["content_value"]),
                          icon:
                              const Icon(Icons.edit, color: Color(0xFF008000)),
                        ),
                        IconButton(
                          onPressed: () =>
                              _deleteContent(int.parse(item["id"])),
                          icon: const Icon(Icons.delete, color: Colors.red),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            )),
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            ElevatedButton(
                onPressed: () => _addText("banner"),
                style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF008000),
                    foregroundColor: Colors.white),
                child: const Text("Agregar Banner")),
            ElevatedButton(
                onPressed: () => _addText("social"),
                style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF008000),
                    foregroundColor: Colors.white),
                child: const Text("Agregar Social")),
          ],
        ),
      ],
    );
  }

  Widget _buildSocialLinksSection() {
    final networks = [
      {
        "section": "social_facebook",
        "name": "Facebook",
        "hint": "https://www.facebook.com/tu_colegio",
        "icon": Icons.facebook,
        "color": const Color(0xFF1877F2),
      },
      {
        "section": "social_instagram",
        "name": "Instagram",
        "hint": "https://www.instagram.com/tu_colegio",
        "icon": Icons.camera_alt,
        "color": const Color(0xFFE1306C),
      },
      {
        "section": "social_youtube",
        "name": "YouTube",
        "hint": "https://www.youtube.com/@tu_colegio",
        "icon": Icons.play_circle_fill,
        "color": const Color(0xFFFF0000),
      },
      {
        "section": "social_x",
        "name": "X (Twitter)",
        "hint": "https://x.com/tu_colegio",
        "icon": Icons.alternate_email,
        "color": const Color(0xFF111827),
      },
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text("Enlaces de Redes Sociales",
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        const Text(
          "Configura o cambia los links de Facebook, Instagram, YouTube y X que aparecen en los botones de la web.",
          style: TextStyle(color: Colors.grey, fontSize: 13),
        ),
        const SizedBox(height: 12),
        ...networks.map((net) {
          final section = net["section"] as String;
          final name = net["name"] as String;
          final hint = net["hint"] as String;
          final icon = net["icon"] as IconData;
          final color = net["color"] as Color;
          final existing = _getSocialLinkItem(section);
          final currentUrl = existing?["content_value"]?.toString() ?? '';

          return Card(
            elevation: 3,
            margin: const EdgeInsets.only(bottom: 10),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: color.withValues(alpha: 0.14),
                child: Icon(icon, color: color),
              ),
              title: Text(name,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text(
                currentUrl.isNotEmpty
                    ? currentUrl
                    : "Sin enlace configurado (toca editar)",
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: currentUrl.isNotEmpty ? Colors.black87 : Colors.grey,
                ),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (currentUrl.isNotEmpty)
                    IconButton(
                      icon: const Icon(Icons.open_in_new,
                          color: Colors.blue, size: 20),
                      tooltip: "Probar enlace",
                      onPressed: () => _launchYouTubeUrl(currentUrl),
                    ),
                  IconButton(
                    icon: Icon(
                      existing != null ? Icons.edit : Icons.add_link,
                      color: const Color(0xFF008000),
                    ),
                    tooltip: existing != null
                        ? "Cambiar enlace de $name"
                        : "Agregar enlace de $name",
                    onPressed: () => _showSocialLinkDialog(
                      section: section,
                      networkName: name,
                      hintUrl: hint,
                      existingItem: existing,
                    ),
                  ),
                  if (existing != null)
                    IconButton(
                      icon:
                          const Icon(Icons.delete, color: Colors.red, size: 20),
                      tooltip: "Eliminar enlace",
                      onPressed: () =>
                          _deleteContent(int.parse(existing["id"].toString())),
                    ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildGallerySection() {
    final galleryImages = _getSectionContent("image")
        .where((item) => item["section"] == "gallery")
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text("Galería de Imágenes",
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        const Text(
          "Límite: 10MB | Formatos: JPG, PNG, GIF, WEBP, etc.",
          style: TextStyle(fontSize: 12, color: Colors.grey),
        ),
        const SizedBox(height: 10),
        if (galleryImages.isEmpty)
          const Card(
              child: Padding(
                  padding: EdgeInsets.all(16.0),
                  child: Column(
                    children: [
                      Icon(Icons.photo_library, size: 50, color: Colors.grey),
                      SizedBox(height: 10),
                      Text("No hay imágenes disponibles"),
                    ],
                  )))
        else
          SizedBox(
            height: 200,
            child: PageView.builder(
              controller: _pageController,
              itemCount: galleryImages.length,
              itemBuilder: (context, index) {
                final item = galleryImages[index];
                return Card(
                  elevation: 5,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                  color: const Color(0xFFFFC107).withValues(alpha: 0.2),
                  child: Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Column(
                      children: [
                        Expanded(
                          child: Image.network(
                            "https://www.inemsoledad.com.co/${item["content_value"]}",
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) =>
                                const Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.error, color: Colors.red, size: 40),
                                SizedBox(height: 5),
                                Text("Error al cargar",
                                    style: TextStyle(fontSize: 12)),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            IconButton(
                                onPressed: () =>
                                    _deleteContent(int.parse(item["id"])),
                                icon: const Icon(Icons.delete,
                                    color: Colors.red)),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        const SizedBox(height: 20),
        ElevatedButton(
            onPressed: () => _showImageUploadDialog(section: 'gallery'),
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF008000),
                foregroundColor: Colors.white),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.add_photo_alternate),
                SizedBox(width: 8),
                Text("Subir Imagen"),
              ],
            )),
      ],
    );
  }

  Widget _buildVideosSection() {
    final sectionVideos = _getSectionContent("video")
        .where((item) => item["section"] != "hero")
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text("Videos",
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        const Text(
          "Límite de tamaño: 200MB | Hasta 20 min | Cualquier formato (se optimiza automáticamente a MP4)",
          style: TextStyle(fontSize: 12, color: Colors.grey),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            ElevatedButton(
                onPressed: () => _addVideo(section: 'videos'),
                style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF008000),
                    foregroundColor: Colors.white),
                child: const Text("Agregar Video URL")),
            ElevatedButton(
                onPressed: () => _showVideoUploadDialog(section: 'videos'),
                style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF008000),
                    foregroundColor: Colors.white),
                child: const Text("Subir Video Local")),
          ],
        ),
        const SizedBox(height: 10),
        if (sectionVideos.isEmpty)
          const Card(
              child: Padding(
                  padding: EdgeInsets.all(16.0),
                  child: Text("No hay videos disponibles")))
        else
          ...sectionVideos.map((item) => Card(
                elevation: 5,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
                color: const Color(0xFFFFC107).withValues(alpha: 0.2),
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    children: [
                      Text("Video ${item["id"]}",
                          style: const TextStyle(
                              fontSize: 18, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 10),
                      if (item["content_value"]
                          .toString()
                          .startsWith("http")) ...[
                        GestureDetector(
                          onTap: () => _launchYouTubeUrl(item["content_value"]),
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                                color: Colors.blue[50],
                                borderRadius: BorderRadius.circular(8)),
                            child: const Text("Ver en YouTube",
                                style: TextStyle(
                                    color: Colors.blue,
                                    decoration: TextDecoration.underline)),
                          ),
                        ),
                      ] else ...[
                        AspectRatio(
                          aspectRatio: 16 / 9,
                          child: Container(
                            color: Colors.black,
                            child: Center(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(Icons.videocam,
                                      color: Colors.white, size: 50),
                                  const SizedBox(height: 10),
                                  Text("Video: ${item["content_value"]}",
                                      style:
                                          const TextStyle(color: Colors.white)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          IconButton(
                            onPressed: () => _showEditContentDialog(
                                int.parse(item["id"]),
                                "videos",
                                "video",
                                item["content_value"]),
                            icon: const Icon(Icons.edit,
                                color: Color(0xFF008000)),
                          ),
                          IconButton(
                              onPressed: () =>
                                  _deleteContent(int.parse(item["id"])),
                              icon:
                                  const Icon(Icons.delete, color: Colors.red)),
                        ],
                      ),
                    ],
                  ),
                ),
              )),
      ],
    );
  }
}
