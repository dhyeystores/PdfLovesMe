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
  Map<String, dynamic>? _capabilities;
  String? _statusError;

  @override
  void initState() {
    super.initState();
    _backendCtrl = TextEditingController(text: widget.api.baseUrl);
    _checkBackend();
  }

  @override
  void dispose() {
    _backendCtrl.dispose();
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
    final base = _backendCtrl.text.trim().isEmpty
        ? 'https://pdflovesme.dhyey.cc'
        : _backendCtrl.text.trim();

    await prefs.setString('backend_url', base);
    widget.api.baseUrl = base;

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
          Text('Backend Connection', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          TextField(
            controller: _backendCtrl,
            decoration: const InputDecoration(
              labelText: 'Backend URL',
              helperText: 'Default: https://pdflovesme.dhyey.cc (or local http://127.0.0.1:8000)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.save_outlined),
            label: const Text('Save & Test Connection'),
          ),
          const SizedBox(height: 20),
          Card(
            child: ListTile(
              leading: const Icon(Icons.cloud_upload_outlined),
              title: const Text('Cloud Media Hosting'),
              subtitle: const Text(
                'Enabled for all users (20 MB limit per file; larger PDFs are automatically compressed before upload).',
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text('Backend Status & Engines', style: Theme.of(context).textTheme.titleMedium),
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
                    Text('Cloud Hosting Ready: ${_capabilities!['media_hosting_configured']}'),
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
