import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'dart:async';
import 'package:image_picker/image_picker.dart';
import 'dart:io';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'INEM Soledad',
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

  Future<void> _login() async {
    try {
      final response = await http.post(
        Uri.parse("https://www.inemsoledad.com.co/api/login.php"),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({
          "username": _usernameController.text,
          "password": _passwordController.text,
        }),
      );

      final data = jsonDecode(response.body);
      if (data["success"] == true) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (context) => HomeScreen(token: data["token"]),
          ),
        );
      } else {
        setState(() {
          _errorMessage = data["error"] ?? "Error al iniciar sesión";
        });
      }
    } catch (e) {
      setState(() {
        _errorMessage = "Error de conexión: $e";
      });
    }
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
                color: Color(0xFF008000),
              ),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _usernameController,
              decoration: InputDecoration(
                labelText: "Usuario",
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                filled: true,
                fillColor: const Color(0xFFFFC107).withOpacity(0.2),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _passwordController,
              obscureText: true,
              decoration: InputDecoration(
                labelText: "Contraseña",
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                filled: true,
                fillColor: const Color(0xFFFFC107).withOpacity(0.2),
              ),
            ),
            const SizedBox(height: 20),
            ElevatedButton(
              onPressed: _login,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF008000),
                foregroundColor: Colors.black,
                padding:
                    const EdgeInsets.symmetric(horizontal: 40, vertical: 15),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child:
                  const Text("Iniciar Sesión", style: TextStyle(fontSize: 18)),
            ),
            if (_errorMessage != null) ...[
              const SizedBox(height: 10),
              Text(
                _errorMessage!,
                style: const TextStyle(color: Colors.red),
              ),
            ],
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
  String _currentSection = "banner";
  bool _isLoading = true;
  String? _errorMessage;
  final PageController _pageController = PageController();
  Timer? _timer;
  int _currentPage = 0;
  final ImagePicker _picker = ImagePicker();

  @override
  void initState() {
    super.initState();
    _fetchContent();
    _startAutoScroll();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _fetchContent() async {
    try {
      final response = await http.get(
        Uri.parse("https://www.inemsoledad.com.co/api/api.php"),
      );
      if (response.statusCode != 200) {
        throw Exception("Error al cargar el contenido: ${response.statusCode}");
      }
      final data = jsonDecode(response.body);
      if (data is! List) {
        throw Exception("Datos no tienen el formato esperado");
      }
      setState(() {
        _content = data;
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _errorMessage = "Error: $e";
        _isLoading = false;
      });
    }
  }

  void _startAutoScroll() {
    _timer = Timer.periodic(const Duration(seconds: 3), (timer) {
      if (_getSectionContent("image").isNotEmpty) {
        _currentPage = (_currentPage + 1) % _getSectionContent("image").length;
        _pageController.animateToPage(
          _currentPage,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
        );
      }
    });
  }

  List<dynamic> _getSectionContent(String contentType, [String? section]) {
    return _content.where((item) {
      if (section != null) {
        return item["content_type"] == contentType &&
            item["section"] == section;
      }
      return item["content_type"] == contentType;
    }).toList();
  }

  Future<void> _addContent(String section, String contentType,
      {String? contentValue, File? file}) async {
    try {
      if (file != null) {
        // Handle file upload
        var request = http.MultipartRequest(
          'POST',
          Uri.parse("https://www.inemsoledad.com.co/api/api.php"),
        );
        request.headers['Authorization'] = widget.token;
        request.fields['section'] = section;
        request.fields['content_type'] = contentType;
        request.files.add(await http.MultipartFile.fromPath('file', file.path));

        var response = await request.send();
        var responseData = await response.stream.bytesToString();
        var data = jsonDecode(responseData);

        if (data["message"] == "Content added") {
          await _fetchContent();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text("Contenido agregado exitosamente")),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(data["error"] ?? "Error al agregar")),
          );
        }
      } else if (contentValue != null) {
        // Handle text-based content
        final response = await http.post(
          Uri.parse("https://www.inemsoledad.com.co/api/api.php"),
          headers: {
            "Content-Type": "application/json",
            "Authorization": widget.token,
          },
          body: jsonEncode({
            "section": section,
            "content_type": contentType,
            "content_value": contentValue,
          }),
        );
        final data = jsonDecode(response.body);
        if (data["message"] == "Content added") {
          await _fetchContent();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text("Contenido agregado exitosamente")),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(data["error"] ?? "Error al agregar")),
          );
        }
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("No se proporcionó contenido ni archivo")),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Error: $e")),
      );
    }
  }

  Future<void> _updateContent(int id, String section, String contentType,
      {String? contentValue, File? file}) async {
    try {
      if (file != null) {
        // Handle file update
        var request = http.MultipartRequest(
          'PUT',
          Uri.parse("https://www.inemsoledad.com.co/api/api.php"),
        );
        request.headers['Authorization'] = widget.token;
        request.fields['id'] = id.toString();
        request.files.add(await http.MultipartFile.fromPath('file', file.path));

        var response = await request.send();
        var responseData = await response.stream.bytesToString();
        var data = jsonDecode(responseData);

        if (data["message"] == "Content updated") {
          await _fetchContent();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text("Contenido actualizado exitosamente")),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(data["error"] ?? "Error al actualizar")),
          );
        }
      } else if (contentValue != null) {
        // Handle text-based update
        final response = await http.put(
          Uri.parse("https://www.inemsoledad.com.co/api/api.php"),
          headers: {
            "Content-Type": "application/json",
            "Authorization": widget.token,
          },
          body: jsonEncode({
            "id": id,
            "content_value": contentValue,
          }),
        );
        final data = jsonDecode(response.body);
        if (data["message"] == "Content updated") {
          await _fetchContent();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text("Contenido actualizado exitosamente")),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(data["error"] ?? "Error al actualizar")),
          );
        }
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("No se proporcionó contenido ni archivo")),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Error: $e")),
      );
    }
  }

  Future<void> _deleteContent(int id) async {
    try {
      final response = await http.delete(
        Uri.parse("https://www.inemsoledad.com.co/api/api.php"),
        headers: {
          "Content-Type": "application/json",
          "Authorization": widget.token,
        },
        body: jsonEncode({"id": id}),
      );
      final data = jsonDecode(response.body);
      if (data["message"] == "Content deleted") {
        await _fetchContent();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Contenido eliminado exitosamente")),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(data["error"] ?? "Error al eliminar")),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Error: $e")),
      );
    }
  }

  Future<File?> _pickImageOrVideo(String contentType,
      {bool fromCamera = false}) async {
    try {
      if (contentType == "image") {
        final XFile? pickedFile = await _picker.pickImage(
          source: fromCamera ? ImageSource.camera : ImageSource.gallery,
        );
        return pickedFile != null ? File(pickedFile.path) : null;
      } else if (contentType == "video") {
        final XFile? pickedFile = fromCamera
            ? await _picker.pickVideo(source: ImageSource.camera)
            : await _picker.pickVideo(source: ImageSource.gallery);
        return pickedFile != null ? File(pickedFile.path) : null;
      }
      return null;
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Error al seleccionar archivo: $e")),
      );
      return null;
    }
  }

  void _showAddContentDialog(String section, String contentType) {
    if (contentType == "text") {
      final TextEditingController controller = TextEditingController();
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: Text("Agregar $contentType"),
          content: TextField(
            controller: controller,
            decoration: const InputDecoration(
              labelText: "Texto",
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancelar"),
            ),
            ElevatedButton(
              onPressed: () {
                _addContent(section, contentType,
                    contentValue: controller.text);
                Navigator.pop(context);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF008000),
                foregroundColor: Colors.black,
              ),
              child: const Text("Agregar"),
            ),
          ],
        ),
      );
    } else {
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: Text("Agregar $contentType"),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ElevatedButton(
                onPressed: () async {
                  final File? file =
                      await _pickImageOrVideo(contentType, fromCamera: false);
                  if (file != null) {
                    _addContent(section, contentType, file: file);
                    Navigator.pop(context);
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF008000),
                  foregroundColor: Colors.black,
                ),
                child: const Text("Seleccionar desde Galería"),
              ),
              const SizedBox(height: 10),
              ElevatedButton(
                onPressed: () async {
                  final File? file =
                      await _pickImageOrVideo(contentType, fromCamera: true);
                  if (file != null) {
                    _addContent(section, contentType, file: file);
                    Navigator.pop(context);
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF008000),
                  foregroundColor: Colors.black,
                ),
                child: Text(
                    contentType == "image" ? "Tomar Foto" : "Grabar Video"),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancelar"),
            ),
          ],
        ),
      );
    }
  }

  void _showEditContentDialog(
      int id, String section, String contentType, String currentValue) {
    if (contentType == "text") {
      final TextEditingController controller =
          TextEditingController(text: currentValue);
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: Text("Editar $contentType"),
          content: TextField(
            controller: controller,
            decoration: const InputDecoration(
              labelText: "Texto",
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancelar"),
            ),
            ElevatedButton(
              onPressed: () {
                _updateContent(id, section, contentType,
                    contentValue: controller.text);
                Navigator.pop(context);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF008000),
                foregroundColor: Colors.black,
              ),
              child: const Text("Actualizar"),
            ),
          ],
        ),
      );
    } else {
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: Text("Editar $contentType"),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text("Valor actual: $currentValue"),
              const SizedBox(height: 10),
              ElevatedButton(
                onPressed: () async {
                  final File? file =
                      await _pickImageOrVideo(contentType, fromCamera: false);
                  if (file != null) {
                    _updateContent(id, section, contentType, file: file);
                    Navigator.pop(context);
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF008000),
                  foregroundColor: Colors.black,
                ),
                child: const Text("Seleccionar desde Galería"),
              ),
              const SizedBox(height: 10),
              ElevatedButton(
                onPressed: () async {
                  final File? file =
                      await _pickImageOrVideo(contentType, fromCamera: true);
                  if (file != null) {
                    _updateContent(id, section, contentType, file: file);
                    Navigator.pop(context);
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF008000),
                  foregroundColor: Colors.black,
                ),
                child: Text(
                    contentType == "image" ? "Tomar Foto" : "Grabar Video"),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancelar"),
            ),
          ],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("INEM Soledad"),
        backgroundColor: const Color(0xFF008000),
        foregroundColor: Colors.black,
      ),
      drawer: Drawer(
        child: ListView(
          children: [
            const DrawerHeader(
              decoration: BoxDecoration(
                color: Color(0xFF008000),
              ),
              child: Text(
                "Menú",
                style: TextStyle(color: Colors.black, fontSize: 24),
              ),
            ),
            ListTile(
              title: const Text("Banner"),
              tileColor: _currentSection == "banner"
                  ? const Color(0xFFFFC107).withOpacity(0.5)
                  : null,
              onTap: () {
                setState(() {
                  _currentSection = "banner";
                });
                Navigator.pop(context);
              },
            ),
            ListTile(
              title: const Text("Redes Sociales"),
              tileColor: _currentSection == "social"
                  ? const Color(0xFFFFC107).withOpacity(0.5)
                  : null,
              onTap: () {
                setState(() {
                  _currentSection = "social";
                });
                Navigator.pop(context);
              },
            ),
            ListTile(
              title: const Text("Galería"),
              tileColor: _currentSection == "gallery"
                  ? const Color(0xFFFFC107).withOpacity(0.5)
                  : null,
              onTap: () {
                setState(() {
                  _currentSection = "gallery";
                });
                Navigator.pop(context);
              },
            ),
            ListTile(
              title: const Text("Videos"),
              tileColor: _currentSection == "videos"
                  ? const Color(0xFFFFC107).withOpacity(0.5)
                  : null,
              onTap: () {
                setState(() {
                  _currentSection = "videos";
                });
                Navigator.pop(context);
              },
            ),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xFF008000)))
          : _errorMessage != null
              ? Center(
                  child: Text(_errorMessage!,
                      style: const TextStyle(color: Colors.red)))
              : SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_currentSection == "banner") ...[
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                "Banner",
                                style: TextStyle(
                                    fontSize: 24, fontWeight: FontWeight.bold),
                              ),
                              ElevatedButton(
                                onPressed: () =>
                                    _showAddContentDialog("banner", "text"),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF008000),
                                  foregroundColor: Colors.black,
                                ),
                                child: const Text("Agregar"),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          ..._getSectionContent("text", "banner")
                              .map((item) => Card(
                                    elevation: 5,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    color: const Color(0xFFFFC107)
                                        .withOpacity(0.2),
                                    child: Padding(
                                      padding: const EdgeInsets.all(16.0),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Expanded(
                                              child: Text(item["content_value"],
                                                  style: const TextStyle(
                                                      fontSize: 18))),
                                          Row(
                                            children: [
                                              IconButton(
                                                onPressed: () =>
                                                    _showEditContentDialog(
                                                  int.parse(item["id"]),
                                                  "banner",
                                                  "text",
                                                  item["content_value"],
                                                ),
                                                icon: const Icon(Icons.edit,
                                                    color: Color(0xFF008000)),
                                              ),
                                              IconButton(
                                                onPressed: () => _deleteContent(
                                                    int.parse(item["id"])),
                                                icon: const Icon(Icons.delete,
                                                    color: Colors.red),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  )),
                        ],
                        if (_currentSection == "social") ...[
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                "Redes Sociales",
                                style: TextStyle(
                                    fontSize: 24, fontWeight: FontWeight.bold),
                              ),
                              ElevatedButton(
                                onPressed: () =>
                                    _showAddContentDialog("social", "text"),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF008000),
                                  foregroundColor: Colors.black,
                                ),
                                child: const Text("Agregar"),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          ..._getSectionContent("text", "social")
                              .map((item) => Card(
                                    elevation: 5,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    color: const Color(0xFFFFC107)
                                        .withOpacity(0.2),
                                    child: Padding(
                                      padding: const EdgeInsets.all(16.0),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Expanded(
                                              child: Text(item["content_value"],
                                                  style: const TextStyle(
                                                      fontSize: 18))),
                                          Row(
                                            children: [
                                              IconButton(
                                                onPressed: () =>
                                                    _showEditContentDialog(
                                                  int.parse(item["id"]),
                                                  "social",
                                                  "text",
                                                  item["content_value"],
                                                ),
                                                icon: const Icon(Icons.edit,
                                                    color: Color(0xFF008000)),
                                              ),
                                              IconButton(
                                                onPressed: () => _deleteContent(
                                                    int.parse(item["id"])),
                                                icon: const Icon(Icons.delete,
                                                    color: Colors.red),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  )),
                        ],
                        if (_currentSection == "gallery") ...[
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                "Galería",
                                style: TextStyle(
                                    fontSize: 24, fontWeight: FontWeight.bold),
                              ),
                              ElevatedButton(
                                onPressed: () =>
                                    _showAddContentDialog("gallery", "image"),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF008000),
                                  foregroundColor: Colors.black,
                                ),
                                child: const Text("Agregar"),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            height: 200,
                            child: PageView.builder(
                              controller: _pageController,
                              itemCount: _getSectionContent("image").length,
                              itemBuilder: (context, index) {
                                final item = _getSectionContent("image")[index];
                                String imageUrl = item["content_value"];
                                if (!imageUrl.startsWith("http")) {
                                  imageUrl =
                                      "https://www.inemsoledad.com.co/$imageUrl";
                                }
                                return Container(
                                  margin: const EdgeInsets.symmetric(
                                      horizontal: 5.0),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: Stack(
                                      children: [
                                        Image.network(
                                          imageUrl,
                                          fit: BoxFit.cover,
                                          width: double.infinity,
                                          height: 200,
                                          errorBuilder:
                                              (context, error, stackTrace) =>
                                                  Container(
                                            color: Colors.grey,
                                            child: const Center(
                                              child: Text(
                                                  "Error al cargar la imagen"),
                                            ),
                                          ),
                                        ),
                                        Positioned(
                                          top: 5,
                                          right: 5,
                                          child: Row(
                                            children: [
                                              IconButton(
                                                onPressed: () =>
                                                    _showEditContentDialog(
                                                  int.parse(item["id"]),
                                                  "gallery",
                                                  "image",
                                                  item["content_value"],
                                                ),
                                                icon: const Icon(Icons.edit,
                                                    color: Colors.white),
                                              ),
                                              IconButton(
                                                onPressed: () => _deleteContent(
                                                    int.parse(item["id"])),
                                                icon: const Icon(Icons.delete,
                                                    color: Colors.red),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                        if (_currentSection == "videos") ...[
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                "Videos",
                                style: TextStyle(
                                    fontSize: 24, fontWeight: FontWeight.bold),
                              ),
                              ElevatedButton(
                                onPressed: () =>
                                    _showAddContentDialog("videos", "video"),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF008000),
                                  foregroundColor: Colors.black,
                                ),
                                child: const Text("Agregar"),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          ..._getSectionContent("video").map((item) => Card(
                                elevation: 5,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                color: const Color(0xFFFFC107).withOpacity(0.2),
                                child: Padding(
                                  padding: const EdgeInsets.all(16.0),
                                  child: Column(
                                    children: [
                                      Text(
                                        "Video ${item["id"]}",
                                        style: const TextStyle(
                                            fontSize: 18,
                                            fontWeight: FontWeight.bold),
                                      ),
                                      const SizedBox(height: 10),
                                      AspectRatio(
                                        aspectRatio: 16 / 9,
                                        child: Container(
                                          color: Colors.black,
                                          child: Center(
                                            child: Text(
                                              "Video: ${item["content_value"]}\n(No se puede reproducir directamente en Flutter)",
                                              style: const TextStyle(
                                                  color: Colors.white),
                                              textAlign: TextAlign.center,
                                            ),
                                          ),
                                        ),
                                      ),
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.end,
                                        children: [
                                          IconButton(
                                            onPressed: () =>
                                                _showEditContentDialog(
                                              int.parse(item["id"]),
                                              "videos",
                                              "video",
                                              item["content_value"],
                                            ),
                                            icon: const Icon(Icons.edit,
                                                color: Color(0xFF008000)),
                                          ),
                                          IconButton(
                                            onPressed: () => _deleteContent(
                                                int.parse(item["id"])),
                                            icon: const Icon(Icons.delete,
                                                color: Colors.red),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              )),
                        ],
                      ],
                    ),
                  ),
                ),
    );
  }
}
