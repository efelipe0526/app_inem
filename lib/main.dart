import 'dart:async';
import 'dart:convert';
import 'dart:io' show File, Platform;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mime/mime.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_compress/video_compress.dart';

// ============================================================================
// PALETA INSTITUCIONAL INEM PRO MAX
// ============================================================================
const Color kInemGreen = Color(0xFF007A33);
const Color kInemGreenDark = Color(0xFF005523);
const Color kInemGold = Color(0xFFFFC107);
const Color kSurfaceBg = Color(0xFFF3F6F4);
const Color kTextDark = Color(0xFF1A2421);
const Color kTextMuted = Color(0xFF5F6F68);

// ============================================================================
// CLIENTE RESILIENTE CON RESPALDO AUTOMÁTICO (Directo Tecnoweb + Proxy Render)
// ============================================================================
class InemApiClient {
  static int _preferredHostIndex = 0; // 0 = directo, 1 = proxy Render

  static const List<String> _loginUrls = [
    'https://www.inemsoledad.com.co/api/login.php',
    'https://inem-proxy-api.onrender.com/api/login.php',
  ];

  static const List<String> _contentUrls = [
    'https://www.inemsoledad.com.co/api/api.php',
    'https://inem-proxy-api.onrender.com/api/api/api.php',
  ];

  static const List<String> _credentialsUrls = [
    'https://www.inemsoledad.com.co/api/change_credentials.php',
    'https://inem-proxy-api.onrender.com/api/change_credentials.php',
  ];

  static const List<String> _visitsUrls = [
    'https://www.inemsoledad.com.co/api/visits.php',
    'https://inem-proxy-api.onrender.com/api/visits.php',
  ];

  static List<int> _orderedIndices() =>
      _preferredHostIndex == 0 ? [0, 1] : [1, 0];

  static Future<http.Response> _runWithFallback(
    List<String> urls,
    Future<http.Response> Function(Uri uri) action,
  ) async {
    Object? lastError;
    for (final idx in _orderedIndices()) {
      final uri = Uri.parse(urls[idx]);
      try {
        final response = await action(uri);
        // Si el servidor responde (aunque sea 401/400), el host está activo
        if (response.statusCode < 500) {
          _preferredHostIndex = idx;
          return response;
        }
        lastError = Exception('Error del servidor (${response.statusCode})');
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? Exception('No se pudo conectar con el servidor');
  }

  static Future<http.Response> login(
    String username,
    String password, {
    required Duration timeout,
  }) {
    return _runWithFallback(
      _loginUrls,
      (uri) => http
          .post(
            uri,
            headers: const {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({'username': username, 'password': password}),
          )
          .timeout(timeout),
    );
  }

  static Future<http.Response> getContent(String token) {
    return _runWithFallback(
      _contentUrls,
      (uri) => http.get(
        uri,
        headers: {'Authorization': token, 'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 15)),
    );
  }

  static Future<http.Response> addContent(
    String token,
    Map<String, dynamic> payload, {
    Duration timeout = const Duration(seconds: 25),
  }) {
    return _runWithFallback(
      _contentUrls,
      (uri) => http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': token,
            },
            body: jsonEncode(payload),
          )
          .timeout(timeout),
    );
  }

  static Future<http.Response> editContent(
    String token,
    int id,
    String value,
  ) {
    return _runWithFallback(
      _contentUrls,
      (uri) => http
          .put(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': token,
            },
            body: jsonEncode({'id': id, 'content_value': value}),
          )
          .timeout(const Duration(seconds: 20)),
    );
  }

  static Future<http.Response> deleteContent(String token, int id) {
    return _runWithFallback(
      _contentUrls,
      (uri) => http
          .delete(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': token,
            },
            body: jsonEncode({'id': id}),
          )
          .timeout(const Duration(seconds: 20)),
    );
  }

  static Future<http.Response> changeCredentials(
    String token,
    Map<String, dynamic> payload,
  ) {
    return _runWithFallback(
      _credentialsUrls,
      (uri) => http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': token,
            },
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 20)),
    );
  }

  static Future<http.Response> getVisitsStats(String token) {
    return _runWithFallback(
      _visitsUrls,
      (uri) => http.get(
        uri,
        headers: {'Authorization': token, 'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 15)),
    );
  }

  static Future<void> uploadMultipart({
    required String token,
    required File file,
    required String section,
    required String contentType,
    required String fileName,
    String? targetFolder,
  }) async {
    final bytes = await file.readAsBytes();
    final mimeType = lookupMimeType(file.path) ??
        (contentType == 'image' ? 'image/jpeg' : 'video/mp4');

    Object? lastError;
    for (final idx in _orderedIndices()) {
      try {
        final request =
            http.MultipartRequest('POST', Uri.parse(_contentUrls[idx]));
        request.fields['section'] = section;
        request.fields['content_type'] = contentType;
        if (targetFolder != null) {
          request.fields['target_folder'] = targetFolder;
        }
        request.files.add(http.MultipartFile.fromBytes(
          'file',
          bytes,
          filename: fileName,
          contentType: MediaType.parse(mimeType),
        ));
        request.headers['Authorization'] = token;

        final streamed =
            await request.send().timeout(const Duration(seconds: 600));
        final body = await streamed.stream.bytesToString();

        if (streamed.statusCode == 200) {
          final data = jsonDecode(body);
          if (data is Map && data['error'] != null) {
            throw Exception(data['error']);
          }
          _preferredHostIndex = idx;
          return;
        }
        lastError = Exception('Error HTTP ${streamed.statusCode}');
      } catch (e) {
        lastError = e;
      }
    }

    // Respaldo final por JSON base64 si multipart falló en ambos hosts
    final base64Resp = await addContent(
      token,
      {
        'section': section,
        'content_type': contentType,
        if (targetFolder != null) 'target_folder': targetFolder,
        'filename': fileName,
        'file_base64': base64Encode(bytes),
      },
      timeout: const Duration(seconds: 600),
    );
    if (base64Resp.statusCode != 200) {
      throw lastError ?? Exception('Error HTTP ${base64Resp.statusCode}');
    }
    final data = jsonDecode(base64Resp.body);
    if (data is Map && data['error'] != null) {
      throw Exception(data['error']);
    }
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: kInemGreen,
      primary: kInemGreen,
      secondary: kInemGold,
      surface: Colors.white,
    );

    return MaterialApp(
      title: 'Colegio INEM Soledad',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: colorScheme,
        scaffoldBackgroundColor: kSurfaceBg,
        appBarTheme: const AppBarTheme(
          backgroundColor: kInemGreen,
          foregroundColor: Colors.white,
          elevation: 0,
          centerTitle: false,
          iconTheme: IconThemeData(color: Colors.white),
          titleTextStyle: TextStyle(
            color: Colors.white,
            fontSize: 19,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.2,
          ),
        ),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: Colors.black.withValues(alpha: 0.06)),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFFF7FAF8),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: Colors.grey.shade300),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: Colors.grey.shade300),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: kInemGreen, width: 2),
          ),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: kInemGreen,
            foregroundColor: Colors.white,
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            textStyle: const TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 14,
            ),
          ),
        ),
      ),
      home: const LoginScreen(),
    );
  }
}

// ============================================================================
// PANTALLA DE INICIO DE SESIÓN PRO MAX
// ============================================================================
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final Connectivity _connectivity = Connectivity();

  String? _errorMessage;
  bool _isLoading = false;
  bool _obscurePassword = true;
  bool _isAutoLoginAttempted = false;

  @override
  void initState() {
    super.initState();
    _checkConnectionAndLoadCredentials();
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _checkConnectionAndLoadCredentials() async {
    try {
      final result = await _connectivity.checkConnectivity();
      if (result == ConnectivityResult.none) {
        if (mounted) {
          setState(() {
            _errorMessage =
                'Sin conexión a internet. Verifica tus datos o Wi-Fi.';
          });
        }
        return;
      }
      await _loadCachedCredentials();
    } catch (_) {
      await _loadCachedCredentials();
    }
  }

  Future<void> _loadCachedCredentials() async {
    if (_isAutoLoginAttempted) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedUser = prefs.getString('cached_username');
      final cachedPass = prefs.getString('cached_password');
      if (cachedUser != null && cachedPass != null && mounted) {
        setState(() {
          _usernameController.text = cachedUser;
          _passwordController.text = cachedPass;
        });
        _isAutoLoginAttempted = true;
        Future.delayed(const Duration(milliseconds: 500), () {
          if (mounted && _usernameController.text.isNotEmpty) {
            _login(isAutoLogin: true);
          }
        });
      }
    } catch (_) {
      _isAutoLoginAttempted = true;
    }
  }

  Future<void> _cacheCredentials(String username, String password) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('cached_username', username);
      await prefs.setString('cached_password', password);
    } catch (_) {}
  }

  Future<void> _clearCachedCredentials() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('cached_username');
      await prefs.remove('cached_password');
    } catch (_) {}
  }

  Future<void> _login({bool isAutoLogin = false}) async {
    final connectivityResult = await _connectivity.checkConnectivity();
    if (connectivityResult == ConnectivityResult.none) {
      if (mounted) {
        setState(() {
          _errorMessage =
              'No hay conexión a internet. Conéctate e intenta nuevamente.';
          _isLoading = false;
        });
      }
      return;
    }

    if (_usernameController.text.trim().isEmpty ||
        _passwordController.text.isEmpty) {
      setState(() => _errorMessage = 'Por favor, completa usuario y contraseña.');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final timeout = isAutoLogin
        ? const Duration(seconds: 12)
        : const Duration(seconds: 18);

    try {
      final response = await InemApiClient.login(
        _usernameController.text.trim(),
        _passwordController.text,
        timeout: timeout,
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true && data['token'] != null) {
          await _cacheCredentials(
            _usernameController.text.trim(),
            _passwordController.text,
          );
          if (!mounted) return;
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => HomeScreen(token: data['token'].toString()),
            ),
          );
        } else {
          if (isAutoLogin) {
            await _clearCachedCredentials();
            _usernameController.clear();
            _passwordController.clear();
          }
          if (mounted) {
            setState(() {
              _errorMessage =
                  data['error']?.toString() ?? 'Usuario o contraseña incorrectos.';
            });
          }
        }
      } else if (response.statusCode == 401) {
        await _clearCachedCredentials();
        if (mounted) {
          setState(() {
            _errorMessage = 'Credenciales inválidas o sesión expirada.';
            _usernameController.clear();
            _passwordController.clear();
          });
        }
      } else {
        if (mounted) {
          setState(() {
            _errorMessage = 'Error del servidor (${response.statusCode}).';
          });
        }
      }
    } on TimeoutException {
      if (mounted) {
        setState(() {
          _errorMessage = isAutoLogin
              ? null
              : 'Tiempo de espera agotado. Intenta nuevamente.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _errorMessage =
              'No se pudo conectar con el servidor. Verifica tu señal de internet e intenta otra vez.';
        });
      }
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kSurfaceBg,
      body: SingleChildScrollView(
        child: Column(
          children: [
            // Cabecera degradada institucional
            Container(
              width: double.infinity,
              padding: EdgeInsets.only(
                top: MediaQuery.of(context).padding.top + 36,
                bottom: 42,
                left: 24,
                right: 24,
              ),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [kInemGreenDark, kInemGreen, Color(0xFF149448)],
                ),
                borderRadius: BorderRadius.only(
                  bottomLeft: Radius.circular(32),
                  bottomRight: Radius.circular(32),
                ),
              ),
              child: Column(
                children: [
                  Container(
                    width: 108,
                    height: 108,
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.22),
                          blurRadius: 18,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: ClipOval(
                      child: Image.asset(
                        'assets/logo_inem.png',
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const Icon(
                          Icons.school_rounded,
                          size: 52,
                          color: kInemGreen,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Colegio INEM Soledad',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      letterSpacing: 0.3,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                    decoration: BoxDecoration(
                      color: kInemGold.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(999),
                      border:
                          Border.all(color: kInemGold.withValues(alpha: 0.65)),
                    ),
                    child: const Text(
                      'Panel de Administración Web',
                      style: TextStyle(
                        color: kInemGold,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Tarjeta de inicio de sesión
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 28),
              child: Card(
                elevation: 4,
                shadowColor: Colors.black.withValues(alpha: 0.08),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'Iniciar sesión',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: kTextDark,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Administra la portada, comunicados, galería y videos en tiempo real.',
                        style: TextStyle(fontSize: 13, color: kTextMuted),
                      ),
                      const SizedBox(height: 20),
                      TextField(
                        controller: _usernameController,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: 'Usuario',
                          prefixIcon:
                              Icon(Icons.person_outline_rounded, color: kInemGreen),
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: _passwordController,
                        obscureText: _obscurePassword,
                        onSubmitted: (_) => _login(isAutoLogin: false),
                        decoration: InputDecoration(
                          labelText: 'Contraseña',
                          prefixIcon: const Icon(Icons.lock_outline_rounded,
                              color: kInemGreen),
                          suffixIcon: IconButton(
                            icon: Icon(
                              _obscurePassword
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              color: kTextMuted,
                            ),
                            onPressed: () => setState(
                                () => _obscurePassword = !_obscurePassword),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      if (_isLoading)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 10),
                          child: Column(
                            children: [
                              CircularProgressIndicator(color: kInemGreen),
                              SizedBox(height: 10),
                              Text(
                                'Conectando con el colegio...',
                                style:
                                    TextStyle(color: kTextMuted, fontSize: 13),
                              ),
                            ],
                          ),
                        )
                      else
                        ElevatedButton.icon(
                          onPressed: () => _login(isAutoLogin: false),
                          style: ElevatedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 15),
                          ),
                          icon: const Icon(Icons.login_rounded),
                          label: const Text(
                            'Ingresar al Panel',
                            style: TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                        ),
                      if (_usernameController.text.isNotEmpty && !_isLoading)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: TextButton(
                            onPressed: _useDifferentAccount,
                            child: Text(
                              '¿No eres ${_usernameController.text}? Cambiar cuenta',
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                        ),
                      if (_errorMessage != null && _errorMessage!.isNotEmpty)
                        Container(
                          margin: const EdgeInsets.only(top: 14),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.red.shade50,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.red.shade200),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.wifi_off_rounded,
                                  color: Colors.red.shade700, size: 20),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _errorMessage!,
                                  style: TextStyle(
                                    color: Colors.red.shade900,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// PANEL PRINCIPAL PRO MAX (5 PESTAÑAS + CACHÉ + CONEXIÓN RESILIENTE)
// ============================================================================
class HomeScreen extends StatefulWidget {
  final String token;
  const HomeScreen({super.key, required this.token});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const String _cacheKey = 'cached_website_content_v1';
  static const MethodChannel _shareChannel =
      MethodChannel('com.example.inem_application/share');

  List<dynamic> _content = [];
  bool _isInitialLoading = true;
  bool _isRefreshing = false;
  bool _isOfflineMode = false;
  String? _blockingError;

  int _selectedTab = 0;
  Timer? _syncTimer;

  final ImagePicker _picker = ImagePicker();
  bool _isUploading = false;
  String _uploadStatusText = '';

  @override
  void initState() {
    super.initState();
    _bootstrap();
    _initShareReceiver();
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    if (!kIsWeb && Platform.isAndroid) {
      _shareChannel.setMethodCallHandler(null);
    }
    super.dispose();
  }

  void _initShareReceiver() {
    if (kIsWeb || !Platform.isAndroid) return;
    _shareChannel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedData' && call.arguments is Map) {
        _handleSharedPayload(Map<dynamic, dynamic>.from(call.arguments as Map));
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final initial = await _shareChannel
            .invokeMethod<dynamic>('getInitialSharedData');
        if (mounted && initial is Map) {
          _handleSharedPayload(Map<dynamic, dynamic>.from(initial));
        }
      } catch (_) {}
    });
  }

  Future<void> _bootstrap() async {
    // 1) Cargar copia en caché primero para que nunca salga pantalla en blanco
    await _loadCachedContent();
    // 2) Sincronizar con el servidor en vivo
    await _fetchContent(silent: _content.isNotEmpty);
    // 3) Sincronización silenciosa cada 45 segundos (nunca borra la pantalla si falla)
    _syncTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (mounted && !_isUploading && !_isRefreshing) {
        _fetchContent(silent: true);
      }
    });
  }

  Future<void> _loadCachedContent() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List && mounted) {
          setState(() {
            _content = decoded;
            _isInitialLoading = false;
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _saveCachedContent(List<dynamic> data) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey, jsonEncode(data));
    } catch (_) {}
  }

  Future<void> _fetchContent({bool silent = false}) async {
    if (!silent && mounted) {
      setState(() {
        _isRefreshing = true;
        if (_content.isEmpty) _isInitialLoading = true;
      });
    }

    try {
      final response = await InemApiClient.getContent(widget.token);
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is List) {
          await _saveCachedContent(data);
          if (mounted) {
            setState(() {
              _content = data;
              _isInitialLoading = false;
              _isRefreshing = false;
              _isOfflineMode = false;
              _blockingError = null;
            });
          }
          return;
        }
      }
      throw Exception('Error HTTP ${response.statusCode}');
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isInitialLoading = false;
        _isRefreshing = false;
        if (_content.isNotEmpty) {
          // Mantener todos los módulos visibles; solo avisar discretamente
          _isOfflineMode = true;
          _blockingError = null;
        } else {
          _blockingError =
              'No fue posible conectar con el servidor del colegio. Verifica tu conexión a internet e intenta de nuevo.';
        }
      });
    }
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              isError ? Icons.error_outline_rounded : Icons.check_circle_rounded,
              color: Colors.white,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(message)),
          ],
        ),
        backgroundColor: isError ? Colors.red.shade700 : kInemGreenDark,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  // Filtros por sección
  List<dynamic> _getHeroItems() =>
      _content.where((i) => i['section'] == 'hero').toList().reversed.toList();

  List<dynamic> _getAvisoItems() => _content
      .where((i) => i['content_type'] == 'image' && i['section'] == 'aviso')
      .toList()
      .reversed
      .toList();

  List<dynamic> _getTextItems() =>
      _content.where((i) => i['content_type'] == 'text').toList();

  List<dynamic> _getGalleryItems() => _content
      .where((i) => i['content_type'] == 'image' && i['section'] == 'gallery')
      .toList()
      .reversed
      .toList();

  List<dynamic> _getVideoItems() => _content
      .where((i) => i['content_type'] == 'video' && i['section'] != 'hero')
      .toList()
      .reversed
      .toList();

  Map<String, dynamic>? _getSocialLinkItem(String section) {
    final matches = _content
        .where((i) => i['content_type'] == 'link' && i['section'] == section)
        .toList();
    if (matches.isEmpty) return null;
    return Map<String, dynamic>.from(matches.last);
  }

  // Utilidades URL y Video
  String _normalizeExternalUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    return 'https://$trimmed';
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
        final streamed =
            await client.send(req).timeout(const Duration(seconds: 8));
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
    } catch (_) {}
    return normalized;
  }

  bool _isTikTokUrl(String rawUrl) {
    return RegExp(
      r'(?:^|\/\/|\.)tiktok\.com(?:\/|$)',
      caseSensitive: false,
    ).hasMatch(rawUrl.trim());
  }

  String _cleanCanonicalTikTokUrl(String rawUrl) {
    var clean = rawUrl.trim();
    clean = clean.replaceFirst(
      RegExp(r'^https?:\/\/(?:m|mobile)\.tiktok\.com', caseSensitive: false),
      'https://www.tiktok.com',
    );
    clean = clean.replaceFirst(
      RegExp(r'^http:\/\/(?:www\.)?tiktok\.com', caseSensitive: false),
      'https://www.tiktok.com',
    );
    clean = clean.replaceFirst(
      RegExp(r'^https:\/\/tiktok\.com', caseSensitive: false),
      'https://www.tiktok.com',
    );

    final userMatch = RegExp(
      r'^(https:\/\/www\.tiktok\.com\/@[^\/?#]+\/(?:video|photo)\/\d+)',
      caseSensitive: false,
    ).firstMatch(clean);
    if (userMatch != null) return userMatch.group(1)!;

    final directMatch = RegExp(
      r'^https:\/\/www\.tiktok\.com\/(?:v|video)\/(\d+)',
      caseSensitive: false,
    ).firstMatch(clean);
    if (directMatch != null) {
      return 'https://www.tiktok.com/video/${directMatch.group(1)!}';
    }

    final embedMatch = RegExp(
      r'^https:\/\/www\.tiktok\.com\/(?:player\/v\d+|embed(?:\/v\d+)?)\/(\d+)',
      caseSensitive: false,
    ).firstMatch(clean);
    if (embedMatch != null) {
      return 'https://www.tiktok.com/video/${embedMatch.group(1)!}';
    }

    return '';
  }

  Future<String> _resolveTikTokShareUrl(String rawUrl) async {
    final normalized = _normalizeExternalUrl(rawUrl);
    final alreadyCanonical = _cleanCanonicalTikTokUrl(normalized);
    if (alreadyCanonical.isNotEmpty) return alreadyCanonical;

    final isShortLink = RegExp(
      r'^https?:\/\/(?:(?:vt|vm)\.tiktok\.com\/|(?:www\.|m\.)?tiktok\.com\/t\/)',
      caseSensitive: false,
    ).hasMatch(normalized);
    if (!isShortLink) return normalized;

    final client = http.Client();
    try {
      var current = normalized;
      for (var hop = 0; hop < 5; hop++) {
        final currentUri = Uri.parse(current);
        final req = http.Request('GET', currentUri)
          ..followRedirects = false
          ..headers['User-Agent'] =
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36';
        final streamed =
            await client.send(req).timeout(const Duration(seconds: 8));
        await streamed.stream.drain<void>();

        final location = streamed.headers['location'];
        if (location == null || location.isEmpty) break;

        final nextUrl = currentUri.resolve(location).toString();
        final canonical = _cleanCanonicalTikTokUrl(nextUrl);
        if (canonical.isNotEmpty) return canonical;

        if (!_isTikTokUrl(nextUrl)) break;
        current = nextUrl;
      }
    } catch (_) {
      // Si falla la resolución en el móvil, el servidor (api.php) también lo resuelve
    } finally {
      client.close();
    }
    return normalized;
  }

  bool _isInstagramUrl(String rawUrl) {
    return RegExp(
      r'(?:^|\/\/|\.)(?:instagram\.com|instagr\.am)(?:\/|$)',
      caseSensitive: false,
    ).hasMatch(rawUrl.trim());
  }

  String _cleanCanonicalInstagramUrl(String rawUrl) {
    var clean = rawUrl.trim();
    clean = clean.replaceFirst(
      RegExp(r'^https?:\/\/(?:m\.)?instagr\.am', caseSensitive: false),
      'https://www.instagram.com',
    );
    clean = clean.replaceFirst(
      RegExp(r'^https?:\/\/(?:m\.)?instagram\.com', caseSensitive: false),
      'https://www.instagram.com',
    );
    clean = clean.replaceFirst(
      RegExp(r'^http:\/\/www\.instagram\.com', caseSensitive: false),
      'https://www.instagram.com',
    );

    final match = RegExp(
      r'^https:\/\/www\.instagram\.com\/(?:(?!share\/)[^\/?#]+\/)?(reels?|p|tv)\/([a-zA-Z0-9_-]+)',
      caseSensitive: false,
    ).firstMatch(clean);
    if (match != null) {
      var kind = match.group(1)!.toLowerCase();
      if (kind == 'reels') kind = 'reel';
      return 'https://www.instagram.com/$kind/${match.group(2)!}/';
    }
    return '';
  }

  Future<String> _resolveInstagramShareUrl(String rawUrl) async {
    final normalized = _normalizeExternalUrl(rawUrl);
    final alreadyCanonical = _cleanCanonicalInstagramUrl(normalized);
    if (alreadyCanonical.isNotEmpty) return alreadyCanonical;

    final isShortLink = RegExp(
      r'^https?:\/\/(?:www\.|m\.)?(?:instagram\.com\/share\/|instagr\.am\/)',
      caseSensitive: false,
    ).hasMatch(normalized);
    if (!isShortLink) return normalized;

    final client = http.Client();
    try {
      var current = normalized;
      for (var hop = 0; hop < 5; hop++) {
        final currentUri = Uri.parse(current);
        final req = http.Request('GET', currentUri)
          ..followRedirects = false
          ..headers['User-Agent'] =
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36';
        final streamed =
            await client.send(req).timeout(const Duration(seconds: 8));
        await streamed.stream.drain<void>();

        final location = streamed.headers['location'];
        if (location == null || location.isEmpty) break;

        final nextUrl = currentUri.resolve(location).toString();
        final canonical = _cleanCanonicalInstagramUrl(nextUrl);
        if (canonical.isNotEmpty) return canonical;

        if (!_isInstagramUrl(nextUrl)) break;
        current = nextUrl;
      }
    } catch (_) {
      // Si falla la resolución en el móvil, el servidor (api.php) también lo resuelve
    } finally {
      client.close();
    }
    return normalized;
  }

  bool _isSupportedVideoLink(String rawUrl) {
    final lower = rawUrl.toLowerCase();
    return lower.contains('youtube.com') ||
        lower.contains('youtu.be') ||
        lower.contains('facebook.com') ||
        lower.contains('fb.watch') ||
        _isTikTokUrl(rawUrl) ||
        _isInstagramUrl(rawUrl);
  }

  String? _extractFirstVideoLink(String text) {
    final matches = RegExp(r'https?:\/\/[^\s]+', caseSensitive: false)
        .allMatches(text);
    for (final m in matches) {
      final candidate = m.group(0)!.replaceAll(RegExp(r'[.,;!?)\]]+$'), '');
      if (_isSupportedVideoLink(candidate)) {
        return candidate;
      }
    }
    return null;
  }

  Future<String> _normalizeVideoUrl(String rawUrl) async {
    final trimmed = rawUrl.trim();
    if (_isInstagramUrl(trimmed)) {
      return await _resolveInstagramShareUrl(trimmed);
    }
    if (_isTikTokUrl(trimmed)) {
      return await _resolveTikTokShareUrl(trimmed);
    }
    if (trimmed.contains('facebook.com') || trimmed.contains('fb.watch')) {
      return await _resolveFacebookShareUrl(trimmed);
    }
    return _normalizeYouTubeUrl(trimmed);
  }

  Future<void> _openExternalUrl(String url) async {
    final uri = Uri.parse(_normalizeExternalUrl(url));
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else {
      _showSnack('No se pudo abrir el enlace.', isError: true);
    }
  }

  // Operaciones CRUD
  Future<void> _addContent(String section, String type, String value,
      {String? successMessage}) async {
    try {
      final response = await InemApiClient.addContent(widget.token, {
        'section': section,
        'content_type': type,
        'content_value': value,
      });
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map && data['error'] != null) {
          throw Exception(data['error']);
        }
        await _fetchContent(silent: true);
        _showSnack(successMessage ?? 'Contenido guardado correctamente.');
      } else {
        throw Exception('Error HTTP ${response.statusCode}');
      }
    } catch (e) {
      _showSnack('Error al guardar: $e', isError: true);
    }
  }

  Future<void> _editContent(int id, String value,
      {String? successMessage}) async {
    try {
      final response = await InemApiClient.editContent(widget.token, id, value);
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map && data['error'] != null) {
          throw Exception(data['error']);
        }
        await _fetchContent(silent: true);
        _showSnack(successMessage ?? 'Cambios guardados correctamente.');
      } else {
        throw Exception('Error HTTP ${response.statusCode}');
      }
    } catch (e) {
      _showSnack('Error al editar: $e', isError: true);
    }
  }

  Future<void> _confirmAndDelete(int id, String label) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirmar eliminación'),
        content: Text('¿Deseas eliminar $label de la página web?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      final response = await InemApiClient.deleteContent(widget.token, id);
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map && data['error'] != null) {
          throw Exception(data['error']);
        }
        await _fetchContent(silent: true);
        _showSnack('Eliminado correctamente.');
      } else {
        throw Exception('Error HTTP ${response.statusCode}');
      }
    } catch (e) {
      _showSnack('Error al eliminar: $e', isError: true);
    }
  }

  // Subida de archivos (imagen y video con compresión MP4)
  Future<File> _prepareVideoForWeb(File originalFile) async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) {
      return originalFile;
    }
    try {
      if (mounted) {
        setState(() => _uploadStatusText = 'Optimizando video a MP4 para la web...');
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
    } catch (_) {}
    return originalFile;
  }

  Future<void> _uploadLocalFiles({
    required List<File> files,
    required bool isImage,
    required String section,
    String? targetFolder,
  }) async {
    if (files.isEmpty) return;
    if (_isUploading) {
      _showSnack('Espera a que termine la subida actual.');
      return;
    }

    setState(() {
      _isUploading = true;
      _uploadStatusText = files.length > 1
          ? 'Preparando ${files.length} archivos...'
          : (isImage ? 'Subiendo imagen...' : 'Preparando video...');
    });

    int uploadedCount = 0;
    int skippedTooLarge = 0;
    int failedCount = 0;

    try {
      for (int i = 0; i < files.length; i++) {
        File file = files[i];
        if (!await file.exists()) {
          failedCount++;
          continue;
        }

        final ts = DateTime.now().millisecondsSinceEpoch + i;
        final origName = file.path.split(RegExp(r'[\/\\]')).last;
        String fileName = section == 'aviso'
            ? 'aviso_$ts.jpg'
            : (origName.isNotEmpty
                ? origName
                : '${isImage ? "img" : "vid"}_$ts.${isImage ? "jpg" : "mp4"}');

        if (!isImage) {
          final prepared = await _prepareVideoForWeb(file);
          if (prepared.path != file.path) {
            file = prepared;
            final base = fileName.contains('.')
                ? fileName.substring(0, fileName.lastIndexOf('.'))
                : fileName;
            fileName = '$base.mp4';
          }
        }

        final fileSize = await file.length();
        final maxSize = isImage ? 10000000 : 200000000;
        if (fileSize > maxSize) {
          skippedTooLarge++;
          continue;
        }

        if (mounted) {
          setState(() {
            _uploadStatusText = files.length > 1
                ? 'Subiendo ${isImage ? "imagen" : "video"} ${i + 1} de ${files.length}...'
                : (isImage
                    ? 'Subiendo imagen...'
                    : 'Subiendo video al servidor...');
          });
        }

        try {
          await InemApiClient.uploadMultipart(
            token: widget.token,
            file: file,
            section: section,
            contentType: isImage ? 'image' : 'video',
            fileName: fileName,
            targetFolder: targetFolder,
          );
          uploadedCount++;
        } catch (_) {
          failedCount++;
        }
      }

      if (uploadedCount > 0) {
        await _fetchContent(silent: true);
      }

      if (uploadedCount > 0 && failedCount == 0 && skippedTooLarge == 0) {
        _showSnack(
          uploadedCount == 1
              ? '${isImage ? "Imagen" : "Video"} publicado exitosamente.'
              : '$uploadedCount imágenes publicadas exitosamente.',
        );
      } else if (uploadedCount > 0) {
        final extras = <String>[];
        if (skippedTooLarge > 0) extras.add('$skippedTooLarge superaron el tamaño máx.');
        if (failedCount > 0) extras.add('$failedCount fallaron');
        _showSnack(
          'Se publicaron $uploadedCount de ${files.length} (${extras.join(", ")}).',
          isError: true,
        );
      } else if (skippedTooLarge > 0) {
        _showSnack(
          '${isImage ? "Imagen" : "Video"} demasiado grande. Máximo ${isImage ? "10 MB" : "200 MB"}.',
          isError: true,
        );
      } else {
        _showSnack('No se pudo subir el archivo. Intenta de nuevo.',
            isError: true);
      }
    } finally {
      if (mounted) {
        setState(() {
          _isUploading = false;
          _uploadStatusText = '';
        });
      }
    }
  }

  Future<void> _pickAndUploadMultipleImages({
    required String section,
    String? targetFolder,
  }) async {
    if (_isUploading) {
      _showSnack('Espera a que termine la subida actual.');
      return;
    }
    try {
      final pickedFiles = await _picker.pickMultiImage();
      if (pickedFiles.isEmpty) return;
      final files = pickedFiles.map((x) => File(x.path)).toList();
      await _uploadLocalFiles(
        files: files,
        isImage: true,
        section: section,
        targetFolder: targetFolder,
      );
    } catch (_) {
      _showSnack('No se pudieron seleccionar las imágenes.', isError: true);
    }
  }

  void _handleSharedPayload(Map<dynamic, dynamic> data) {
    if (!mounted) return;
    final type = data['type']?.toString() ?? '';
    if (type == 'images') {
      final rawPaths = (data['paths'] as List?) ?? const [];
      final files = rawPaths
          .map((p) => File(p.toString()))
          .where((f) => f.existsSync())
          .toList();
      if (files.isEmpty) return;
      _showSharedMediaDestinationSheet(files: files, isImage: true);
    } else if (type == 'video') {
      final rawPaths = (data['paths'] as List?) ?? const [];
      final files = rawPaths
          .map((p) => File(p.toString()))
          .where((f) => f.existsSync())
          .toList();
      if (files.isEmpty) return;
      _showSharedMediaDestinationSheet(files: files, isImage: false);
    } else if (type == 'text') {
      final text = data['text']?.toString().trim() ?? '';
      if (text.isEmpty) return;
      _showSharedTextDestinationSheet(text);
    }
  }

  void _showSharedMediaDestinationSheet({
    required List<File> files,
    required bool isImage,
  }) {
    final count = files.length;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                isImage
                    ? (count == 1
                        ? '1 imagen recibida'
                        : '$count imágenes recibidas')
                    : 'Video recibido',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: kTextDark,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Elige en qué sección de la página web deseas publicar:',
                style: TextStyle(fontSize: 13, color: kTextMuted),
              ),
              if (isImage) ...[
                const SizedBox(height: 12),
                SizedBox(
                  height: 76,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: files.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, idx) => ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.file(
                        files[idx],
                        width: 76,
                        height: 76,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              if (isImage) ...[
                ListTile(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  tileColor: kSurfaceBg,
                  leading: CircleAvatar(
                    backgroundColor: Colors.indigo.withValues(alpha: 0.14),
                    child: Icon(Icons.photo_library_rounded,
                        color: Colors.indigo.shade700),
                  ),
                  title: const Text('Publicar en Galería',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() => _selectedTab = 3);
                    _uploadLocalFiles(
                      files: files,
                      isImage: true,
                      section: 'gallery',
                    );
                  },
                ),
                const SizedBox(height: 10),
                ListTile(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  tileColor: kSurfaceBg,
                  leading: CircleAvatar(
                    backgroundColor: Colors.orange.withValues(alpha: 0.16),
                    child: Icon(Icons.campaign_rounded,
                        color: Colors.orange.shade800),
                  ),
                  title: const Text('Publicar en Avisos',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() => _selectedTab = 1);
                    _uploadLocalFiles(
                      files: files,
                      isImage: true,
                      section: 'aviso',
                      targetFolder: 'aviso',
                    );
                  },
                ),
                const SizedBox(height: 10),
                ListTile(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  tileColor: kSurfaceBg,
                  leading: CircleAvatar(
                    backgroundColor: kInemGreen.withValues(alpha: 0.14),
                    child: const Icon(Icons.view_carousel_rounded,
                        color: kInemGreen),
                  ),
                  title: const Text('Publicar en Portada Principal',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() => _selectedTab = 0);
                    _uploadLocalFiles(
                      files: files,
                      isImage: true,
                      section: 'hero',
                    );
                  },
                ),
              ] else ...[
                ListTile(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  tileColor: kSurfaceBg,
                  leading: CircleAvatar(
                    backgroundColor: Colors.red.withValues(alpha: 0.14),
                    child: Icon(Icons.video_library_rounded,
                        color: Colors.red.shade700),
                  ),
                  title: const Text('Publicar en Videos',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() => _selectedTab = 4);
                    _uploadLocalFiles(
                      files: files,
                      isImage: false,
                      section: 'videos',
                    );
                  },
                ),
                const SizedBox(height: 10),
                ListTile(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  tileColor: kSurfaceBg,
                  leading: CircleAvatar(
                    backgroundColor: kInemGreen.withValues(alpha: 0.14),
                    child: const Icon(Icons.view_carousel_rounded,
                        color: kInemGreen),
                  ),
                  title: const Text('Publicar en Portada Principal',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() => _selectedTab = 0);
                    _uploadLocalFiles(
                      files: files,
                      isImage: false,
                      section: 'hero',
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _publishSharedVideoLink(String rawUrl, String section) async {
    setState(() {
      _isUploading = true;
      _uploadStatusText = 'Procesando enlace de video...';
    });
    try {
      final normalized = await _normalizeVideoUrl(rawUrl);
      await _addContent(
        section,
        'video',
        normalized,
        successMessage: section == 'hero'
            ? 'Video agregado a la portada principal.'
            : 'Video agregado correctamente.',
      );
    } finally {
      if (mounted) {
        setState(() {
          _isUploading = false;
          _uploadStatusText = '';
        });
      }
    }
  }

  void _showSharedTextDestinationSheet(String sharedText) {
    final detectedVideoUrl = _extractFirstVideoLink(sharedText);
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                detectedVideoUrl != null
                    ? 'Enlace de video recibido'
                    : 'Texto recibido',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: kTextDark,
                ),
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: kSurfaceBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.grey.shade300),
                ),
                child: Text(
                  sharedText,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, color: kTextDark),
                ),
              ),
              const SizedBox(height: 16),
              if (detectedVideoUrl != null) ...[
                ListTile(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  tileColor: kSurfaceBg,
                  leading: CircleAvatar(
                    backgroundColor: kInemGreen.withValues(alpha: 0.14),
                    child: const Icon(Icons.view_carousel_rounded,
                        color: kInemGreen),
                  ),
                  title: const Text('Publicar video en Portada Principal',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() => _selectedTab = 0);
                    _publishSharedVideoLink(detectedVideoUrl, 'hero');
                  },
                ),
                const SizedBox(height: 10),
                ListTile(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  tileColor: kSurfaceBg,
                  leading: CircleAvatar(
                    backgroundColor: Colors.red.withValues(alpha: 0.14),
                    child: Icon(Icons.video_library_rounded,
                        color: Colors.red.shade700),
                  ),
                  title: const Text('Publicar video en sección Videos',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() => _selectedTab = 4);
                    _publishSharedVideoLink(detectedVideoUrl, 'videos');
                  },
                ),
                const SizedBox(height: 10),
              ],
              ListTile(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                tileColor: kSurfaceBg,
                leading: CircleAvatar(
                  backgroundColor: Colors.teal.withValues(alpha: 0.14),
                  child: Icon(Icons.post_add_rounded,
                      color: Colors.teal.shade700),
                ),
                title: const Text('Publicar como Texto (Comunicados)',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('Te deja editar el texto antes de guardar',
                    style: TextStyle(fontSize: 12)),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() => _selectedTab = 2);
                  _showTextDialog(section: 'social', initialValue: sharedText);
                },
              ),
              const SizedBox(height: 10),
              ListTile(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                tileColor: kSurfaceBg,
                leading: CircleAvatar(
                  backgroundColor: const Color(0xFF3A4046).withValues(alpha: 0.14),
                  child: const Icon(Icons.title_rounded,
                      color: Color(0xFF3A4046)),
                ),
                title: const Text('Publicar como Texto de Banner',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() => _selectedTab = 2);
                  _showTextDialog(section: 'banner', initialValue: sharedText);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickAndUpload({
    required bool isImage,
    required ImageSource source,
    required String section,
    String? targetFolder,
  }) async {
    if (_isUploading) {
      _showSnack('Espera a que termine la subida actual.');
      return;
    }

    try {
      final pickedFile = isImage
          ? await _picker.pickImage(
              source: source,
              maxWidth: source == ImageSource.camera ? 1920 : null,
              maxHeight: source == ImageSource.camera ? 1080 : null,
              imageQuality: source == ImageSource.camera ? 85 : null,
            )
          : await _picker.pickVideo(
              source: source,
              maxDuration: const Duration(minutes: 20),
            );

      if (pickedFile == null) return;

      setState(() {
        _isUploading = true;
        _uploadStatusText =
            isImage ? 'Subiendo imagen...' : 'Preparando video...';
      });

      File file = File(pickedFile.path);
      final ts = DateTime.now().millisecondsSinceEpoch;
      String fileName = section == 'aviso'
          ? 'aviso_$ts.jpg'
          : (pickedFile.name.isNotEmpty
              ? pickedFile.name
              : '${isImage ? "img" : "vid"}_$ts.${isImage ? "jpg" : "mp4"}');

      if (!isImage) {
        final prepared = await _prepareVideoForWeb(file);
        if (prepared.path != file.path) {
          file = prepared;
          final base = fileName.contains('.')
              ? fileName.substring(0, fileName.lastIndexOf('.'))
              : fileName;
          fileName = '$base.mp4';
        }
      }

      final fileSize = await file.length();
      final maxSize = isImage ? 10000000 : 200000000;
      if (fileSize > maxSize) {
        _showSnack(
          '${isImage ? "Imagen" : "Video"} demasiado grande (${(fileSize / 1000000).toStringAsFixed(1)} MB). Máximo ${isImage ? "10 MB" : "200 MB"}.',
          isError: true,
        );
        return;
      }

      if (mounted) {
        setState(() => _uploadStatusText =
            isImage ? 'Subiendo imagen...' : 'Subiendo video al servidor...');
      }

      await InemApiClient.uploadMultipart(
        token: widget.token,
        file: file,
        section: section,
        contentType: isImage ? 'image' : 'video',
        fileName: fileName,
        targetFolder: targetFolder,
      );

      await _fetchContent(silent: true);
      _showSnack(
        '${isImage ? "Imagen" : "Video"} publicado exitosamente.',
      );
    } catch (e) {
      _showSnack('No se pudo subir el archivo. Intenta de nuevo.', isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _isUploading = false;
          _uploadStatusText = '';
        });
      }
    }
  }

  // Diálogos interactivos
  void _showMediaPickerSheet({
    required bool isImage,
    required String section,
    String? targetFolder,
    required String title,
  }) {
    final bool hasCamera = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: kTextDark,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                isImage
                    ? 'Puedes elegir 1 o varias imágenes a la vez (JPG, PNG, WEBP, HEIC) · Máx 10 MB c/u'
                    : 'Cualquier formato de video (se optimiza automáticamente a MP4) · Máx 200 MB',
                style: const TextStyle(fontSize: 12.5, color: kTextMuted),
              ),
              const SizedBox(height: 16),
              ListTile(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                tileColor: kSurfaceBg,
                leading: CircleAvatar(
                  backgroundColor: kInemGreen.withValues(alpha: 0.14),
                  child: Icon(
                    isImage
                        ? Icons.photo_library_rounded
                        : Icons.video_library_rounded,
                    color: kInemGreen,
                  ),
                ),
                title: Text(
                  isImage
                      ? 'Elegir desde Galería (1 o varias fotos)'
                      : 'Elegir desde Galería',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  if (isImage) {
                    _pickAndUploadMultipleImages(
                      section: section,
                      targetFolder: targetFolder,
                    );
                  } else {
                    _pickAndUpload(
                      isImage: false,
                      source: ImageSource.gallery,
                      section: section,
                      targetFolder: targetFolder,
                    );
                  }
                },
              ),
              if (hasCamera) ...[
                const SizedBox(height: 10),
                ListTile(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  tileColor: kSurfaceBg,
                  leading: CircleAvatar(
                    backgroundColor: kInemGold.withValues(alpha: 0.25),
                    child: Icon(
                      isImage
                          ? Icons.camera_alt_rounded
                          : Icons.videocam_rounded,
                      color: kInemGreenDark,
                    ),
                  ),
                  title: Text(
                    isImage ? 'Tomar Foto con Cámara' : 'Grabar Video',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _pickAndUpload(
                      isImage: isImage,
                      source: ImageSource.camera,
                      section: section,
                      targetFolder: targetFolder,
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _showAddVideoLinkDialog({required String section}) {
    final controller = TextEditingController();
    final isHero = section == 'hero';
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isHero
            ? 'Enlace de Video o Publicación'
            : 'Agregar Enlace (YT / FB / TT / IG)'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: controller,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Enlace del video o publicación',
                hintText: 'YouTube, Facebook, TikTok o Instagram',
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Acepta YouTube (normal y Shorts), Facebook (videos/Reels), TikTok (vt.tiktok.com) e Instagram (Reels y publicaciones públicas).',
              style: TextStyle(fontSize: 12, color: kTextMuted),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () async {
              final raw = controller.text.trim();
              if (raw.isEmpty) return;
              Navigator.pop(ctx);
              setState(() {
                _isUploading = true;
                _uploadStatusText = 'Procesando enlace de video...';
              });
              try {
                final normalized = await _normalizeVideoUrl(raw);
                await _addContent(
                  section,
                  'video',
                  normalized,
                  successMessage: isHero
                      ? 'Video agregado a la portada principal.'
                      : 'Video agregado correctamente.',
                );
              } finally {
                if (mounted) {
                  setState(() {
                    _isUploading = false;
                    _uploadStatusText = '';
                  });
                }
              }
            },
            child: const Text('Publicar'),
          ),
        ],
      ),
    );
  }

  void _showTextDialog({
    required String section,
    int? editId,
    String initialValue = '',
  }) {
    final controller = TextEditingController(text: initialValue);
    final isSocial = section == 'social';
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          editId != null
              ? 'Editar ${isSocial ? "Publicación" : "Banner"}'
              : (isSocial ? 'Nueva Publicación' : 'Nuevo Texto de Banner'),
        ),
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
                      'Puedes escribir todo el texto que quieras con párrafos; en la web crecerá hacia abajo sin scroll.',
                      style: TextStyle(fontSize: 12, color: kTextMuted),
                    ),
                  ),
                TextField(
                  controller: controller,
                  minLines: isSocial ? 6 : 2,
                  maxLines: isSocial ? 14 : 4,
                  keyboardType: TextInputType.multiline,
                  decoration: InputDecoration(
                    labelText: isSocial ? 'Contenido' : 'Texto del banner',
                    alignLabelWithHint: true,
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () {
              final text = controller.text.trim();
              if (text.isEmpty) return;
              Navigator.pop(ctx);
              if (editId != null) {
                _editContent(editId, text);
              } else {
                _addContent(section, 'text', text);
              }
            },
            child: Text(editId != null ? 'Guardar' : 'Publicar'),
          ),
        ],
      ),
    );
  }

  void _showEditVideoUrlDialog(int id, String currentUrl) {
    final controller = TextEditingController(text: currentUrl);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Editar enlace de video'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: 'URL de YouTube, Facebook, TikTok o Instagram',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () async {
              final raw = controller.text.trim();
              if (raw.isEmpty) return;
              Navigator.pop(ctx);
              final normalized = await _normalizeVideoUrl(raw);
              await _editContent(id, normalized);
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
  }

  void _showSocialLinkDialog({
    required String section,
    required String networkName,
    required String hintUrl,
    Map<String, dynamic>? existingItem,
  }) {
    final controller = TextEditingController(
      text: existingItem != null ? existingItem['content_value'].toString() : '',
    );
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existingItem != null
            ? 'Cambiar enlace de $networkName'
            : 'Agregar enlace de $networkName'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: controller,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: 'URL de $networkName',
                hintText: hintUrl,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'El botón de la web se actualizará automáticamente con este enlace.',
              style: TextStyle(fontSize: 12, color: kTextMuted),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () {
              final url = _normalizeExternalUrl(controller.text);
              if (url.isEmpty) return;
              Navigator.pop(ctx);
              if (existingItem != null) {
                _editContent(
                  int.parse(existingItem['id'].toString()),
                  url,
                  successMessage: 'Enlace de $networkName actualizado.',
                );
              } else {
                _addContent(
                  section,
                  'link',
                  url,
                  successMessage: 'Enlace de $networkName guardado.',
                );
              }
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
  }

  void _showFullImage(String url) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(16),
        child: Stack(
          children: [
            InteractiveViewer(
              child: Center(
                child: Image.network(url, fit: BoxFit.contain),
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: Colors.black54),
                icon: const Icon(Icons.close, color: Colors.white),
                onPressed: () => Navigator.pop(ctx),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showChangePasswordDialog() {
    final userCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final newPassCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cambiar Contraseña'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: userCtrl,
              decoration: const InputDecoration(labelText: 'Usuario actual'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: passCtrl,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Contraseña actual'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: newPassCtrl,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Nueva contraseña'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () async {
              if (userCtrl.text.isEmpty ||
                  passCtrl.text.isEmpty ||
                  newPassCtrl.text.isEmpty) {
                _showSnack('Completa todos los campos.', isError: true);
                return;
              }
              try {
                final response = await InemApiClient.changeCredentials(
                  widget.token,
                  {
                    'current_username': userCtrl.text.trim(),
                    'current_password': passCtrl.text,
                    'new_password': newPassCtrl.text,
                  },
                );
                if (response.statusCode == 200) {
                  final data = jsonDecode(response.body);
                  if (data['success'] == true) {
                    if (ctx.mounted) Navigator.pop(ctx);
                    _showSnack('Contraseña actualizada correctamente.');
                  } else {
                    _showSnack(data['error']?.toString() ?? 'Error al cambiar.',
                        isError: true);
                  }
                } else {
                  _showSnack('Error del servidor.', isError: true);
                }
              } catch (_) {
                _showSnack('No se pudo conectar con el servidor.',
                    isError: true);
              }
            },
            child: const Text('Cambiar'),
          ),
        ],
      ),
    );
  }

  void _showVisitsStatsSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _VisitsStatsSheet(token: widget.token),
    );
  }

  Future<void> _logout() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('cached_username');
      await prefs.remove('cached_password');
    } catch (_) {}
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );
  }

  // ============================================================================
  // UI PRINCIPAL
  // ============================================================================
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leadingWidth: 52,
        leading: Padding(
          padding: const EdgeInsets.only(left: 12, top: 8, bottom: 8),
          child: Container(
            padding: const EdgeInsets.all(2),
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
            ),
            child: ClipOval(
              child: Image.asset(
                'assets/logo_inem.png',
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) =>
                    const Icon(Icons.school, color: kInemGreen, size: 20),
              ),
            ),
          ),
        ),
        title: const Text('Colegio INEM Soledad'),
        actions: [
          IconButton(
            tooltip: 'Estadísticas de visitas',
            onPressed: _showVisitsStatsSheet,
            icon: const Icon(Icons.bar_chart_rounded),
          ),
          IconButton(
            tooltip: 'Actualizar datos',
            onPressed: _isRefreshing ? null : () => _fetchContent(silent: false),
            icon: _isRefreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
          PopupMenuButton<String>(
            tooltip: 'Opciones',
            icon: const Icon(Icons.more_vert_rounded),
            onSelected: (value) {
              if (value == 'stats') {
                _showVisitsStatsSheet();
              } else if (value == 'password') {
                _showChangePasswordDialog();
              } else if (value == 'web') {
                _openExternalUrl('https://www.inemsoledad.com.co');
              } else if (value == 'logout') {
                _logout();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'stats',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.bar_chart_rounded, color: kInemGreen),
                  title: Text('Estadísticas de visitas'),
                ),
              ),
              PopupMenuItem(
                value: 'web',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.language_rounded, color: kInemGreen),
                  title: Text('Ver página web'),
                ),
              ),
              PopupMenuItem(
                value: 'password',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.lock_reset_rounded, color: kInemGreen),
                  title: Text('Cambiar contraseña'),
                ),
              ),
              PopupMenuDivider(),
              PopupMenuItem(
                value: 'logout',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.logout_rounded, color: Colors.red),
                  title: Text('Cerrar sesión',
                      style: TextStyle(color: Colors.red)),
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (_isUploading)
            Container(
              width: double.infinity,
              color: kInemGreenDark,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: kInemGold,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _uploadStatusText.isNotEmpty
                          ? _uploadStatusText
                          : 'Subiendo archivo...',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (_isOfflineMode)
            Material(
              color: Colors.amber.shade100,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(
                  children: [
                    Icon(Icons.cloud_off_rounded,
                        size: 18, color: Colors.amber.shade900),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Conexión inestable · Mostrando copia guardada',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.amber.shade900,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _fetchContent(silent: false),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 30),
                      ),
                      child: const Text('Reintentar'),
                    ),
                  ],
                ),
              ),
            ),
          Expanded(child: _buildBody()),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedTab,
        backgroundColor: Colors.white,
        indicatorColor: kInemGreen.withValues(alpha: 0.14),
        onDestinationSelected: (idx) => setState(() => _selectedTab = idx),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.view_carousel_outlined),
            selectedIcon: Icon(Icons.view_carousel_rounded, color: kInemGreen),
            label: 'Portada',
          ),
          NavigationDestination(
            icon: Icon(Icons.campaign_outlined),
            selectedIcon: Icon(Icons.campaign_rounded, color: kInemGreen),
            label: 'Avisos',
          ),
          NavigationDestination(
            icon: Icon(Icons.article_outlined),
            selectedIcon: Icon(Icons.article_rounded, color: kInemGreen),
            label: 'Textos',
          ),
          NavigationDestination(
            icon: Icon(Icons.photo_library_outlined),
            selectedIcon: Icon(Icons.photo_library_rounded, color: kInemGreen),
            label: 'Galería',
          ),
          NavigationDestination(
            icon: Icon(Icons.video_library_outlined),
            selectedIcon: Icon(Icons.video_library_rounded, color: kInemGreen),
            label: 'Videos',
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_isInitialLoading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: kInemGreen),
            SizedBox(height: 14),
            Text('Cargando módulos del colegio...',
                style: TextStyle(color: kTextMuted)),
          ],
        ),
      );
    }

    if (_blockingError != null && _content.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.wifi_off_rounded,
                      size: 54, color: Colors.orange.shade700),
                  const SizedBox(height: 14),
                  const Text(
                    'Sin conexión por el momento',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: kTextDark,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _blockingError!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: kTextMuted, fontSize: 13.5),
                  ),
                  const SizedBox(height: 20),
                  ElevatedButton.icon(
                    onPressed: () => _fetchContent(silent: false),
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Reintentar conexión'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final tabWidgets = [
      _buildHeroTab(),
      _buildAvisosTab(),
      _buildTextsAndSocialTab(),
      _buildGalleryTab(),
      _buildVideosTab(),
    ];

    return RefreshIndicator(
      color: kInemGreen,
      onRefresh: () => _fetchContent(silent: false),
      child: tabWidgets[_selectedTab],
    );
  }

  // ============================================================================
  // TAB 1: PORTADA PRINCIPAL + RESUMEN
  // ============================================================================
  Widget _buildHeroTab() {
    final heroItems = _getHeroItems();
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        // Tarjetas de resumen rápido
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _statPill('Portada', heroItems.length, Icons.view_carousel_rounded,
                  kInemGreen, () => setState(() => _selectedTab = 0)),
              _statPill('Avisos', _getAvisoItems().length,
                  Icons.campaign_rounded, Colors.orange.shade700,
                  () => setState(() => _selectedTab = 1)),
              _statPill('Textos', _getTextItems().length, Icons.article_rounded,
                  Colors.teal.shade700, () => setState(() => _selectedTab = 2)),
              _statPill('Galería', _getGalleryItems().length,
                  Icons.photo_library_rounded, Colors.indigo.shade600,
                  () => setState(() => _selectedTab = 3)),
              _statPill('Videos', _getVideoItems().length,
                  Icons.video_library_rounded, Colors.red.shade700,
                  () => setState(() => _selectedTab = 4)),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _sectionHeader(
          title: 'Portada Principal',
          subtitle:
              'Cambia el banner superior de la web por un enlace (YouTube, Facebook, TikTok, Instagram), un video local o imágenes.',
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                onPressed: _isUploading
                    ? null
                    : () => _showAddVideoLinkDialog(section: 'hero'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFC62828),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                icon: const Icon(Icons.link_rounded, size: 18),
                label: const Text('Enlace',
                    overflow: TextOverflow.ellipsis),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ElevatedButton.icon(
                onPressed: _isUploading
                    ? null
                    : () => _showMediaPickerSheet(
                          isImage: false,
                          section: 'hero',
                          title: 'Subir Video a Portada',
                        ),
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                icon: const Icon(Icons.videocam_rounded, size: 18),
                label: const Text('Video'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ElevatedButton.icon(
                onPressed: _isUploading
                    ? null
                    : () => _showMediaPickerSheet(
                          isImage: true,
                          section: 'hero',
                          title: 'Subir Imagen a Portada',
                        ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: kInemGreenDark,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                icon: const Icon(Icons.image_rounded, size: 18),
                label: const Text('Imagen'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (heroItems.isEmpty)
          _emptyStateCard(
            icon: Icons.web_asset_rounded,
            title: 'Portada automática activa',
            subtitle:
                'Aún no has fijado un video o imagen aquí. La web muestra imágenes de la galería como respaldo.',
          )
        else
          ...heroItems.map(_buildHeroItemCard),
      ],
    );
  }

  Widget _statPill(String label, int count, IconData icon, Color color,
      VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.black.withValues(alpha: 0.06)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 15,
                backgroundColor: color.withValues(alpha: 0.14),
                child: Icon(icon, size: 16, color: color),
              ),
              const SizedBox(width: 9),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$count',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: kTextDark,
                      height: 1.1,
                    ),
                  ),
                  Text(
                    label,
                    style: const TextStyle(fontSize: 11.5, color: kTextMuted),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeroItemCard(dynamic item) {
    final id = int.parse(item['id'].toString());
    final value = item['content_value'].toString();
    final isVideo = item['content_type'] == 'video';
    final isYouTube =
        value.contains('youtube.com') || value.contains('youtu.be');
    final isFacebook =
        value.contains('facebook.com') || value.contains('fb.watch');
    final isTikTok = _isTikTokUrl(value);
    final isInstagram = _isInstagramUrl(value);
    final isExternalLink = isYouTube || isFacebook || isTikTok || isInstagram;
    final fullUrl = value.startsWith('http')
        ? value
        : 'https://www.inemsoledad.com.co/$value';

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _badgeChip(
                  isInstagram
                      ? 'Instagram'
                      : isTikTok
                          ? 'TikTok'
                          : isFacebook
                              ? 'Facebook'
                              : isYouTube
                                  ? 'YouTube'
                                  : isVideo
                                      ? 'Video Local'
                                      : 'Imagen Portada',
                  isInstagram
                      ? const Color(0xFFE1306C)
                      : isTikTok
                          ? const Color(0xFFEE1D52)
                          : isFacebook
                              ? const Color(0xFF1877F2)
                              : isYouTube
                                  ? Colors.red.shade700
                                  : kInemGreen,
                ),
                const Spacer(),
                if (isExternalLink)
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, color: kInemGreen),
                    tooltip: 'Editar enlace',
                    onPressed: () => _showEditVideoUrlDialog(id, value),
                  ),
                IconButton(
                  icon: Icon(Icons.delete_outline_rounded,
                      color: Colors.red.shade600),
                  tooltip: 'Eliminar',
                  onPressed: () =>
                      _confirmAndDelete(id, 'este elemento de portada'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (!isVideo)
              GestureDetector(
                onTap: () => _showFullImage(fullUrl),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.network(
                    fullUrl,
                    height: 185,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      height: 120,
                      color: kSurfaceBg,
                      alignment: Alignment.center,
                      child: const Text('Vista previa no disponible'),
                    ),
                  ),
                ),
              )
            else if (isExternalLink)
              InkWell(
                onTap: () => _openExternalUrl(value),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: isInstagram
                        ? const Color(0xFFE1306C).withValues(alpha: 0.08)
                        : isTikTok
                            ? const Color(0xFFEE1D52).withValues(alpha: 0.08)
                            : isFacebook
                                ? const Color(0xFF1877F2).withValues(alpha: 0.08)
                                : Colors.red.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        isInstagram
                            ? Icons.camera_alt_rounded
                            : isTikTok
                                ? Icons.music_note_rounded
                                : isFacebook
                                    ? Icons.facebook_rounded
                                    : Icons.play_circle_fill_rounded,
                        color: isInstagram
                            ? const Color(0xFFE1306C)
                            : isTikTok
                                ? const Color(0xFFEE1D52)
                                : isFacebook
                                    ? const Color(0xFF1877F2)
                                    : Colors.red.shade700,
                        size: 28,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          value,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: isInstagram
                                ? const Color(0xFFC13584)
                                : isTikTok
                                    ? const Color(0xFFBE123C)
                                    : isFacebook
                                        ? const Color(0xFF1877F2)
                                        : Colors.red.shade800,
                          ),
                        ),
                      ),
                      const Icon(Icons.open_in_new_rounded,
                          size: 18, color: kTextMuted),
                    ],
                  ),
                ),
              )
            else
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF131B23),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.movie_rounded,
                        color: kInemGold, size: 28),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ============================================================================
  // TAB 2: AVISOS INICIALES
  // ============================================================================
  Widget _buildAvisosTab() {
    final avisos = _getAvisoItems();
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        _sectionHeader(
          title: 'Avisos Iniciales',
          subtitle:
              'Imágenes emergentes que ven los visitantes al abrir la página web.',
          trailing: ElevatedButton.icon(
            onPressed: _isUploading
                ? null
                : () => _showMediaPickerSheet(
                      isImage: true,
                      section: 'aviso',
                      targetFolder: 'aviso',
                      title: 'Agregar Aviso Inicial',
                    ),
            icon: const Icon(Icons.add_photo_alternate_rounded, size: 18),
            label: const Text('Nuevo'),
          ),
        ),
        const SizedBox(height: 14),
        if (avisos.isEmpty)
          _emptyStateCard(
            icon: Icons.campaign_outlined,
            title: 'No hay avisos activos',
            subtitle: 'Toca "Nuevo" para publicar un aviso emergente.',
          )
        else
          ...avisos.map((item) {
            final id = int.parse(item['id'].toString());
            final imgUrl =
                'https://www.inemsoledad.com.co/${item['content_value']}';
            return Card(
              margin: const EdgeInsets.only(bottom: 14),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  GestureDetector(
                    onTap: () => _showFullImage(imgUrl),
                    child: Image.network(
                      imgUrl,
                      height: 220,
                      width: double.infinity,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => Container(
                        height: 140,
                        color: kSurfaceBg,
                        alignment: Alignment.center,
                        child: const Text('Error al cargar aviso'),
                      ),
                    ),
                  ),
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    child: Row(
                      children: [
                        _badgeChip('Aviso #$id', Colors.orange.shade800),
                        const Spacer(),
                        TextButton.icon(
                          onPressed: () => _confirmAndDelete(id, 'este aviso'),
                          icon: Icon(Icons.delete_outline_rounded,
                              color: Colors.red.shade600, size: 19),
                          label: Text('Eliminar',
                              style: TextStyle(color: Colors.red.shade600)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  // ============================================================================
  // TAB 3: TEXTOS (BANNER Y REDES SIN SCROLL) + ENLACES DE REDES SOCIALES
  // ============================================================================
  Widget _buildTextsAndSocialTab() {
    final texts = _getTextItems();
    final networks = [
      {
        'section': 'social_facebook',
        'name': 'Facebook',
        'hint': 'https://www.facebook.com/tu_colegio',
        'icon': Icons.facebook_rounded,
        'color': const Color(0xFF1877F2),
      },
      {
        'section': 'social_instagram',
        'name': 'Instagram',
        'hint': 'https://www.instagram.com/tu_colegio',
        'icon': Icons.camera_alt_rounded,
        'color': const Color(0xFFE1306C),
      },
      {
        'section': 'social_youtube',
        'name': 'YouTube',
        'hint': 'https://www.youtube.com/@tu_colegio',
        'icon': Icons.play_circle_fill_rounded,
        'color': const Color(0xFFFF0000),
      },
      {
        'section': 'social_x',
        'name': 'X (Twitter)',
        'hint': 'https://x.com/tu_colegio',
        'icon': Icons.alternate_email_rounded,
        'color': const Color(0xFF111827),
      },
      {
        'section': 'social_tiktok',
        'name': 'TikTok',
        'hint': 'https://www.tiktok.com/@inemsoledad',
        'icon': Icons.music_note_rounded,
        'color': const Color(0xFFEE1D52),
      },
    ];

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        _sectionHeader(
          title: 'Banner y Publicaciones',
          subtitle:
              'El contenido de Redes Sociales crece hacia abajo en la web sin límite ni scroll.',
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                onPressed: () => _showTextDialog(section: 'banner'),
                style: ElevatedButton.styleFrom(backgroundColor: kInemGreenDark),
                icon: const Icon(Icons.title_rounded, size: 18),
                label: const Text('Nuevo Banner'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ElevatedButton.icon(
                onPressed: () => _showTextDialog(section: 'social'),
                icon: const Icon(Icons.post_add_rounded, size: 18),
                label: const Text('Nueva Publicación'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (texts.isEmpty)
          _emptyStateCard(
            icon: Icons.article_outlined,
            title: 'Sin textos publicados',
            subtitle: 'Agrega un texto de banner o una publicación institucional.',
          )
        else
          ...texts.map((item) {
            final id = int.parse(item['id'].toString());
            final section = item['section'].toString();
            final value = item['content_value'].toString();
            final isBanner = section == 'banner';
            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _badgeChip(
                          isBanner ? 'Banner Principal' : 'Redes Sociales',
                          isBanner ? const Color(0xFF3A4046) : kInemGreen,
                        ),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.edit_outlined,
                              color: kInemGreen),
                          tooltip: 'Editar',
                          onPressed: () => _showTextDialog(
                            section: section,
                            editId: id,
                            initialValue: value,
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.delete_outline_rounded,
                              color: Colors.red.shade600),
                          tooltip: 'Eliminar',
                          onPressed: () =>
                              _confirmAndDelete(id, 'esta publicación'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      value,
                      style: const TextStyle(
                        fontSize: 14.5,
                        height: 1.45,
                        color: kTextDark,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
        const SizedBox(height: 22),
        _sectionHeader(
          title: 'Enlaces de Redes Sociales',
          subtitle:
              'Configura o cambia los links de los botones oficiales en la web.',
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: List.generate(networks.length, (i) {
              final net = networks[i];
              final section = net['section'] as String;
              final name = net['name'] as String;
              final hint = net['hint'] as String;
              final icon = net['icon'] as IconData;
              final color = net['color'] as Color;
              final existing = _getSocialLinkItem(section);
              final url = existing?['content_value']?.toString() ?? '';

              return Column(
                children: [
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: color.withValues(alpha: 0.12),
                      child: Icon(icon, color: color, size: 22),
                    ),
                    title: Text(name,
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(
                      url.isNotEmpty ? url : 'Sin enlace configurado',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: url.isNotEmpty ? kTextDark : kTextMuted,
                      ),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (url.isNotEmpty)
                          IconButton(
                            icon: const Icon(Icons.open_in_new_rounded,
                                size: 20, color: Colors.blue),
                            tooltip: 'Probar enlace',
                            onPressed: () => _openExternalUrl(url),
                          ),
                        IconButton(
                          icon: Icon(
                            existing != null
                                ? Icons.edit_outlined
                                : Icons.add_link_rounded,
                            color: kInemGreen,
                          ),
                          tooltip: existing != null ? 'Cambiar' : 'Agregar',
                          onPressed: () => _showSocialLinkDialog(
                            section: section,
                            networkName: name,
                            hintUrl: hint,
                            existingItem: existing,
                          ),
                        ),
                        if (existing != null)
                          IconButton(
                            icon: Icon(Icons.delete_outline_rounded,
                                size: 20, color: Colors.red.shade600),
                            tooltip: 'Eliminar',
                            onPressed: () => _confirmAndDelete(
                              int.parse(existing['id'].toString()),
                              'el enlace de $name',
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (i < networks.length - 1)
                    Divider(height: 1, color: Colors.grey.shade200),
                ],
              );
            }),
          ),
        ),
      ],
    );
  }

  // ============================================================================
  // TAB 4: GALERÍA DE IMÁGENES (GRID 2 COLUMNAS)
  // ============================================================================
  Widget _buildGalleryTab() {
    final images = _getGalleryItems();
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        _sectionHeader(
          title: 'Galería de Imágenes',
          subtitle: 'Toca cualquier fotografía para ampliarla.',
          trailing: ElevatedButton.icon(
            onPressed: _isUploading
                ? null
                : () => _showMediaPickerSheet(
                      isImage: true,
                      section: 'gallery',
                      title: 'Subir Foto a Galería',
                    ),
            icon: const Icon(Icons.add_photo_alternate_rounded, size: 18),
            label: const Text('Subir'),
          ),
        ),
        const SizedBox(height: 14),
        if (images.isEmpty)
          _emptyStateCard(
            icon: Icons.photo_library_outlined,
            title: 'Sin fotografías en galería',
            subtitle: 'Sube fotos desde tu celular o toma una foto nueva.',
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: images.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: 0.95,
            ),
            itemBuilder: (_, idx) {
              final item = images[idx];
              final id = int.parse(item['id'].toString());
              final url =
                  'https://www.inemsoledad.com.co/${item['content_value']}';
              return Card(
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    GestureDetector(
                      onTap: () => _showFullImage(url),
                      child: Image.network(
                        url,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const Center(
                          child: Icon(Icons.broken_image_outlined,
                              color: kTextMuted),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Material(
                        color: Colors.black54,
                        shape: const CircleBorder(),
                        child: IconButton(
                          constraints: const BoxConstraints(
                              minWidth: 34, minHeight: 34),
                          padding: EdgeInsets.zero,
                          icon: const Icon(Icons.delete_outline_rounded,
                              color: Colors.white, size: 18),
                          onPressed: () =>
                              _confirmAndDelete(id, 'esta fotografía'),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }

  // ============================================================================
  // TAB 5: VIDEOS
  // ============================================================================
  Widget _buildVideosTab() {
    final videos = _getVideoItems();
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        _sectionHeader(
          title: 'Videos Institucionales',
          subtitle:
              'Agrega enlaces de YouTube, Facebook, TikTok o Instagram, o sube videos desde tu celular.',
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                onPressed: _isUploading
                    ? null
                    : () => _showAddVideoLinkDialog(section: 'videos'),
                style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFC62828)),
                icon: const Icon(Icons.link_rounded, size: 18),
                label: const Text('Enlace Video',
                    overflow: TextOverflow.ellipsis),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ElevatedButton.icon(
                onPressed: _isUploading
                    ? null
                    : () => _showMediaPickerSheet(
                          isImage: false,
                          section: 'videos',
                          title: 'Subir Video Local',
                        ),
                icon: const Icon(Icons.video_call_rounded, size: 19),
                label: const Text('Subir Video'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (videos.isEmpty)
          _emptyStateCard(
            icon: Icons.video_library_outlined,
            title: 'No hay videos publicados',
            subtitle:
                'Publica enlaces de YouTube, Facebook, TikTok o Instagram, o sube un video desde tu galería.',
          )
        else
          ...videos.map((item) {
            final id = int.parse(item['id'].toString());
            final value = item['content_value'].toString();
            final isExternal = value.startsWith('http');
            final isFacebook =
                value.contains('facebook.com') || value.contains('fb.watch');
            final isTikTok = _isTikTokUrl(value);
            final isInstagram = _isInstagramUrl(value);

            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _badgeChip(
                          isInstagram
                              ? 'Instagram'
                              : isTikTok
                                  ? 'TikTok'
                                  : isFacebook
                                      ? 'Facebook'
                                      : isExternal
                                          ? 'YouTube / Enlace'
                                          : 'Video Local',
                          isInstagram
                              ? const Color(0xFFE1306C)
                              : isTikTok
                                  ? const Color(0xFFEE1D52)
                                  : isFacebook
                                      ? const Color(0xFF1877F2)
                                      : isExternal
                                          ? Colors.red.shade700
                                          : kInemGreen,
                        ),
                        const Spacer(),
                        if (isExternal)
                          IconButton(
                            icon: const Icon(Icons.edit_outlined,
                                color: kInemGreen),
                            onPressed: () => _showEditVideoUrlDialog(id, value),
                          ),
                        IconButton(
                          icon: Icon(Icons.delete_outline_rounded,
                              color: Colors.red.shade600),
                          onPressed: () => _confirmAndDelete(id, 'este video'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    InkWell(
                      onTap: isExternal ? () => _openExternalUrl(value) : null,
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: isExternal
                              ? kSurfaceBg
                              : const Color(0xFF131B23),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              isInstagram
                                  ? Icons.camera_alt_rounded
                                  : isTikTok
                                      ? Icons.music_note_rounded
                                      : isFacebook
                                          ? Icons.facebook_rounded
                                          : isExternal
                                              ? Icons.play_circle_fill_rounded
                                              : Icons.movie_rounded,
                              color: isInstagram
                                  ? const Color(0xFFE1306C)
                                  : isTikTok
                                      ? const Color(0xFFEE1D52)
                                      : isFacebook
                                          ? const Color(0xFF1877F2)
                                          : isExternal
                                              ? Colors.red.shade700
                                              : kInemGold,
                              size: 28,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                value,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: isExternal ? kTextDark : Colors.white,
                                ),
                              ),
                            ),
                            if (isExternal)
                              const Icon(Icons.open_in_new_rounded,
                                  size: 18, color: kTextMuted),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  // Widgets auxiliares reutilizables
  Widget _sectionHeader({
    required String title,
    required String subtitle,
    Widget? trailing,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: kTextDark,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: const TextStyle(fontSize: 12.5, color: kTextMuted),
              ),
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 10),
          trailing,
        ],
      ],
    );
  }

  Widget _badgeChip(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontWeight: FontWeight.w700,
          fontSize: 12,
        ),
      ),
    );
  }

  Widget _emptyStateCard({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        child: Column(
          children: [
            Icon(icon, size: 46, color: kInemGreen.withValues(alpha: 0.45)),
            const SizedBox(height: 10),
            Text(
              title,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 15.5,
                color: kTextDark,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: kTextMuted),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// PANEL DE ESTADÍSTICAS DE VISITAS (BAJO DEMANDA: DÍA, MES, AÑO Y TOTAL)
// ============================================================================
class _VisitsStatsSheet extends StatefulWidget {
  final String token;
  const _VisitsStatsSheet({required this.token});

  @override
  State<_VisitsStatsSheet> createState() => _VisitsStatsSheetState();
}

class _VisitsStatsSheetState extends State<_VisitsStatsSheet> {
  bool _isLoading = true;
  String? _error;
  Map<String, dynamic>? _stats;

  static const List<String> _monthNames = [
    '',
    'Ene',
    'Feb',
    'Mar',
    'Abr',
    'May',
    'Jun',
    'Jul',
    'Ago',
    'Sep',
    'Oct',
    'Nov',
    'Dic',
  ];

  @override
  void initState() {
    super.initState();
    _loadStats();
  }

  Future<void> _loadStats() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final response = await InemApiClient.getVisitsStats(widget.token);
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['success'] == true) {
          if (mounted) {
            setState(() {
              _stats = Map<String, dynamic>.from(decoded);
              _isLoading = false;
            });
          }
          return;
        }
        throw Exception(
          decoded is Map && decoded['error'] != null
              ? decoded['error'].toString()
              : 'Respuesta inválida del servidor',
        );
      }
      throw Exception('Error HTTP ${response.statusCode}');
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _error =
              'No se pudieron cargar las estadísticas. Verifica que api/visits.php esté desplegado en el servidor y tu conexión a internet.';
        });
      }
    }
  }

  int _readInt(Map<String, dynamic>? section, String key) {
    if (section == null) return 0;
    return int.tryParse(section[key]?.toString() ?? '0') ?? 0;
  }

  String _formatDateLabel(String isoDate) {
    final parts = isoDate.split('-');
    if (parts.length != 3) return isoDate;
    final m = int.tryParse(parts[1]) ?? 0;
    final mLabel = (m >= 1 && m <= 12) ? _monthNames[m] : parts[1];
    return '${parts[2]} $mLabel';
  }

  String _formatMonthLabel(String ym) {
    final parts = ym.split('-');
    if (parts.length != 2) return ym;
    final m = int.tryParse(parts[1]) ?? 0;
    final mLabel = (m >= 1 && m <= 12) ? _monthNames[m] : parts[1];
    return '$mLabel ${parts[0]}';
  }

  Widget _statCard({
    required String title,
    required String subtitle,
    required int visits,
    required int unique,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '$visits',
            style: const TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w800,
              color: kTextDark,
              height: 1.05,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '$unique ${unique == 1 ? "visitante único" : "visitantes únicos"}',
            style: const TextStyle(fontSize: 11.5, color: kTextMuted),
          ),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 11,
              color: color.withValues(alpha: 0.85),
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.of(context).size.height * 0.82;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: kInemGreen.withValues(alpha: 0.14),
                    child: const Icon(Icons.bar_chart_rounded,
                        color: kInemGreen),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Estadísticas de Visitas',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: kTextDark,
                          ),
                        ),
                        Text(
                          'Página web inemsoledad.com.co (Hora Colombia)',
                          style: TextStyle(fontSize: 12, color: kTextMuted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Actualizar',
                    onPressed: _isLoading ? null : _loadStats,
                    icon: const Icon(Icons.refresh_rounded, color: kInemGreen),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (_isLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 42),
                  child: Column(
                    children: [
                      CircularProgressIndicator(color: kInemGreen),
                      SizedBox(height: 12),
                      Text(
                        'Consultando visitas...',
                        style: TextStyle(color: kTextMuted),
                      ),
                    ],
                  ),
                )
              else if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Column(
                    children: [
                      Icon(Icons.cloud_off_rounded,
                          size: 44, color: Colors.orange.shade700),
                      const SizedBox(height: 10),
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style:
                            const TextStyle(fontSize: 13, color: kTextMuted),
                      ),
                      const SizedBox(height: 14),
                      ElevatedButton.icon(
                        onPressed: _loadStats,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Reintentar'),
                      ),
                    ],
                  ),
                )
              else
                Flexible(
                  child: SingleChildScrollView(
                    child: _buildStatsContent(),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatsContent() {
    final stats = _stats!;
    final todayMap = stats['today'] is Map
        ? Map<String, dynamic>.from(stats['today'] as Map)
        : null;
    final monthMap = stats['month'] is Map
        ? Map<String, dynamic>.from(stats['month'] as Map)
        : null;
    final yearMap = stats['year'] is Map
        ? Map<String, dynamic>.from(stats['year'] as Map)
        : null;
    final totalMap = stats['total'] is Map
        ? Map<String, dynamic>.from(stats['total'] as Map)
        : null;

    final todayDate = stats['today_date']?.toString() ?? '';
    final monthLabel = _formatMonthLabel(monthMap?['label']?.toString() ?? '');
    final yearLabel = yearMap?['label']?.toString() ?? '';

    final recentDays = (stats['recent_days'] as List?) ?? const [];
    final recentMonths = (stats['recent_months'] as List?) ?? const [];
    final maxDayVisits = recentDays.fold<int>(1, (prev, item) {
      final v = int.tryParse((item as Map)['visits']?.toString() ?? '0') ?? 0;
      return v > prev ? v : prev;
    });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 1.25,
          children: [
            _statCard(
              title: 'Hoy',
              subtitle: _formatDateLabel(todayDate),
              visits: _readInt(todayMap, 'visits'),
              unique: _readInt(todayMap, 'unique'),
              icon: Icons.today_rounded,
              color: kInemGreen,
            ),
            _statCard(
              title: 'Este Mes',
              subtitle: monthLabel,
              visits: _readInt(monthMap, 'visits'),
              unique: _readInt(monthMap, 'unique'),
              icon: Icons.calendar_month_rounded,
              color: Colors.indigo.shade600,
            ),
            _statCard(
              title: 'Este Año',
              subtitle: 'Año $yearLabel',
              visits: _readInt(yearMap, 'visits'),
              unique: _readInt(yearMap, 'unique'),
              icon: Icons.date_range_rounded,
              color: Colors.teal.shade700,
            ),
            _statCard(
              title: 'Total Histórico',
              subtitle: 'Acumulado',
              visits: _readInt(totalMap, 'visits'),
              unique: _readInt(totalMap, 'unique'),
              icon: Icons.public_rounded,
              color: Colors.orange.shade800,
            ),
          ],
        ),
        const SizedBox(height: 18),
        const Text(
          'Últimos 7 días',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: kTextDark,
          ),
        ),
        const SizedBox(height: 8),
        if (recentDays.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: kSurfaceBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Text(
              'Aún no se registran visitas desde la activación del contador.',
              style: TextStyle(fontSize: 13, color: kTextMuted),
            ),
          )
        else
          ...recentDays.map((item) {
            final row = Map<String, dynamic>.from(item as Map);
            final date = row['date']?.toString() ?? '';
            final visits = int.tryParse(row['visits']?.toString() ?? '0') ?? 0;
            final unique = int.tryParse(row['unique']?.toString() ?? '0') ?? 0;
            final ratio = (visits / maxDayVisits).clamp(0.05, 1.0);
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        _formatDateLabel(date),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: kTextDark,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '$visits visitas · $unique únicos',
                        style:
                            const TextStyle(fontSize: 12, color: kTextMuted),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: ratio,
                      minHeight: 7,
                      backgroundColor: Colors.grey.shade200,
                      valueColor:
                          const AlwaysStoppedAnimation<Color>(kInemGreen),
                    ),
                  ),
                ],
              ),
            );
          }),
        if (recentMonths.isNotEmpty) ...[
          const SizedBox(height: 12),
          const Text(
            'Resumen mensual',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: kTextDark,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: kSurfaceBg,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              children: List.generate(recentMonths.length, (i) {
                final row = Map<String, dynamic>.from(recentMonths[i] as Map);
                final m = row['month']?.toString() ?? '';
                final v = int.tryParse(row['visits']?.toString() ?? '0') ?? 0;
                final u = int.tryParse(row['unique']?.toString() ?? '0') ?? 0;
                return Column(
                  children: [
                    ListTile(
                      dense: true,
                      title: Text(
                        _formatMonthLabel(m),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      trailing: Text(
                        '$v visitas ($u únicos)',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: kInemGreenDark,
                        ),
                      ),
                    ),
                    if (i < recentMonths.length - 1)
                      Divider(height: 1, color: Colors.grey.shade300),
                  ],
                );
              }),
            ),
          ),
        ],
      ],
    );
  }
}
