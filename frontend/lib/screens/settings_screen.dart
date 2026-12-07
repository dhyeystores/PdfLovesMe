import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/backend_api.dart';

class SettingsScreen extends StatefulWidget {
  final BackendApi api;
  final VoidCallback onSettingsSaved;

  const SettingsScreen({
    super.key,
    required this.api,
    required this.onSettingsSaved,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _backendCtrl;
  late final TextEditingController _mediaUrlCtrl;
  late final TextEditingController _mediaKeyCtrl;
  Map<String, dynamic>? _capabilities;
  String? _statusError;

  @override
  void initState() {
    super.initState();
    _backendCtrl = TextEditingController(text: widget.api.baseUrl);
    _mediaUrlCtrl = TextEditingController(text: widget.api.mediaApiUrl);
    _mediaKeyCtrl = TextEditingController(text: widget.api.mediaApiKey);
    _checkBackend();
  }

  @override
  void dispose() {
    _backendCtrl.dispose();
    _mediaUrlCtrl.dispose();
    _mediaKeyCtrl.dispose();
    super.dispose();
  }

  Future<void> _checkBackend() async {
    setState(() => _statusError = null);
    try {
      final cap = await widget.api.getCapabilities();
      if (mounted) setState(() => _capabilities = cap);
    } catch (e) {
      if (mounted) {
        setState(() {
          _capabilities = null;
          _statusError = e.toString();
        });
      }
    }
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    final base = _backendCtrl.text.trim().isEmpty ? 'http://127.0.0.1:8000' : _backendCtrl.text.trim();
    final mediaUrl = _mediaUrlCtrl.text.trim();
    final mediaKey = _mediaKeyCtrl.text.trim();

    await prefs.setString('backend_url', base);
    await prefs.setString('media_api_url', mediaUrl);
    await prefs.setString('media_api_key', mediaKey);

    widget.api.baseUrl = base;
    widget.api.mediaApiUrl = mediaUrl;
    widget.api.mediaApiKey = mediaKey;

    widget.onSettingsSaved();
    await _checkBackend();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Settings saved.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final engines = (_capabilities?['engines'] as Map<String, dynamic>?) ?? {};
    return Scaffold(
      appBar: AppBar(title: const Text('Settings & Engines')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Local Python Backend', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          TextField(
            controller: _backendCtrl,
            decoration: const InputDecoration(
              labelText: 'Backend URL',
              helperText: 'Use http://127.0.0.1:8000 on Desktop/Web, or http://10.0.2.2:8000 on Android Emulator',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 20),
          Text('Optional Cloud Media Hosting API', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          TextField(
            controller: _mediaUrlCtrl,
            decoration: const InputDecoration(
              labelText: 'Media Hosting Upload URL (Optional)',
              hintText: 'https://your-media-api.example.com/upload',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _mediaKeyCtrl,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Media Hosting API Key / Token (Optional)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.save_outlined),
            label: const Text('Save & Test Connection'),
          ),
          const SizedBox(height: 24),
          Text('Backend Status & Local Engines', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (_statusError != null)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text('Offline / Unreachable: $_statusError'),
              ),
            )
          else if (_capabilities != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Database Mode: ${_capabilities!['db_mode']}'),
                    Text('Media API Configured: ${_capabilities!['media_hosting_configured']}'),
                    const Divider(height: 20),
                    ...engines.entries.map(
                      (e) => Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(e.key),
                          Icon(
                            e.value == true ? Icons.check_circle : Icons.cancel_outlined,
                            color: e.value == true ? Colors.green : Colors.grey,
                            size: 18,
                          ),
                        ],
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
