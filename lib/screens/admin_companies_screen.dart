// screens/admin_companies_screen.dart
// Every company and the drawer granularity it runs on — platform admin only.
//
// WHY IT EXISTS: a shop that chooses the wrong mode gets a cash-up that can never be
// right (two cash boxes pooled into one figure, or one box split in two). Correcting it
// used to need the shop's manager: this screen is the support route, and it is audited
// server-side with the platform as the actor (`shift_mode.admin_change`).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../config/api_config.dart';
import '../utils/helpers.dart';
import '../utils/i18n.dart';

class AdminCompaniesScreen extends StatefulWidget {
  final String adminToken;

  const AdminCompaniesScreen({super.key, required this.adminToken});

  @override
  State<AdminCompaniesScreen> createState() => _AdminCompaniesScreenState();
}

class _AdminCompaniesScreenState extends State<AdminCompaniesScreen> {
  List<Map<String, dynamic>> _companies = const [];
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final response = await http.get(
        Uri.parse(ApiConfig.adminCompanies),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${widget.adminToken}',
        },
      );
      if (!mounted) return;
      if (response.statusCode != 200) {
        setState(() {
          _loading = false;
          _failed = true;
        });
        return;
      }
      final decoded = jsonDecode(response.body);
      setState(() {
        _companies = decoded is List
            ? decoded
                .whereType<Map>()
                .map((row) => Map<String, dynamic>.from(row))
                .toList()
            : const [];
        _loading = false;
      });
    } catch (e) {
      debugPrint('❌ AdminCompaniesScreen load error: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  Future<void> _setMode(int companyId, String mode) async {
    try {
      final response = await http.patch(
        Uri.parse(ApiConfig.adminCompanyShiftMode(companyId)),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${widget.adminToken}',
        },
        body: jsonEncode({'mode': mode}),
      );
      if (!mounted) return;
      if (response.statusCode == 200) {
        setState(() {
          for (final company in _companies) {
            if (company['id'] == companyId) company['shift_mode'] = mode;
          }
        });
        Helpers.showToast(t('shiftModeChanged'));
        return;
      }
      // The shop must cash up first: a shift open right now keeps taking sales into a
      // container the new mode no longer looks for.
      final key = response.statusCode == 409
          ? 'shiftModeLocked'
          : (response.statusCode == 401 || response.statusCode == 403)
              ? 'admin_wrongPassword'
              : 'shiftModeFailed';
      Helpers.showToast(t(key), isError: true);
    } catch (e) {
      debugPrint('❌ AdminCompaniesScreen setMode error: $e');
      if (mounted) Helpers.showToast(t('shiftModeFailed'), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).primaryColor;

    return Scaffold(
      appBar: AppBar(
        title: Text(t('adminCompaniesTitle')),
        backgroundColor: primary,
        foregroundColor: Colors.white,
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _failed
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      t('adminCompaniesFailed'),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: Colors.grey[700]),
                    ),
                  ),
                )
              : _companies.isEmpty
                  ? Center(
                      child: Text(
                        t('adminCompaniesEmpty'),
                        style: TextStyle(fontSize: 13, color: Colors.grey[600]),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: _companies.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final company = _companies[index];
                        final id = int.tryParse('${company['id']}') ?? 0;
                        final mode =
                            (company['shift_mode'] ?? 'shop').toString();
                        final users =
                            int.tryParse('${company['userCount']}') ?? 0;
                        return ListTile(
                          title: Text(
                            '${company['name'] ?? ''}',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          subtitle: Text(
                            '${t('adminCompaniesUsers')}: $users',
                            style: const TextStyle(fontSize: 11),
                          ),
                          trailing: DropdownButton<String>(
                            value: mode == 'per_staff' ? 'per_staff' : 'shop',
                            underline: const SizedBox.shrink(),
                            items: [
                              for (final value in const ['shop', 'per_staff'])
                                DropdownMenuItem(
                                  value: value,
                                  child: Text(
                                    t(value == 'shop'
                                        ? 'shiftModeShop'
                                        : 'shiftModePerStaff'),
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                            ],
                            onChanged: (value) {
                              if (value == null || value == mode) return;
                              _setMode(id, value);
                            },
                          ),
                        );
                      },
                    ),
    );
  }
}
