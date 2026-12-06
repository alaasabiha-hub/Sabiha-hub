import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_config.dart';
import 'cashier_invoice_draft.dart';
import 'cashier_pin_entry.dart';
import 'qa_pos_simulation.dart';

/// Uses the centre's existing default branch without exposing a branch selector.
class CashierPointOfSaleEntry extends StatefulWidget {
  const CashierPointOfSaleEntry({
    super.key,
    required this.client,
    this.onLanguageChanged,
  });
  final SupabaseClient client;
  final Future<void> Function(String languageCode)? onLanguageChanged;
  @override
  State<CashierPointOfSaleEntry> createState() =>
      _CashierPointOfSaleEntryState();
}

class _CashierPointOfSaleEntryState extends State<CashierPointOfSaleEntry> {
  late final SupabaseCashierCartGateway gateway;
  late final Future<Map<String, dynamic>> access = resolveAccess();
  bool replaced = false;
  bool pinVerified = false;
  String? activeDraftId;

  @override
  void initState() {
    super.initState();
    gateway = SupabaseCashierCartGateway(widget.client);
  }

  @override
  void dispose() {
    final headers = Map<String, String>.from(widget.client.headers)
      ..remove('x-cashier-pin-session');
    widget.client.headers = headers;
    gateway.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>> resolveAccess() async {
    if (!gateway.current || replaced) {
      throw StateError('Cashier session unavailable');
    }
    final value = await gateway.client
        .rpc('default_branch_id')
        .timeout(const Duration(seconds: 20));
    if (!gateway.current || replaced || value is! String || value.isEmpty) {
      throw StateError('Centre unavailable');
    }
    final context = await gateway.client
        .rpc('cashier_pin_context', params: {'p_branch': value})
        .timeout(const Duration(seconds: 20));
    if (!gateway.current || replaced || context is! Map) {
      throw StateError('Cashier access unavailable');
    }
    return {'branch_id': value, ...Map<String, dynamic>.from(context)};
  }

  @override
  void didUpdateWidget(covariant CashierPointOfSaleEntry oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client) {
      replaced = true;
      gateway.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    // A dedicated compile-time QA route lets operators exercise the same POS
    // entry point while every write stays in the isolated simulation ledger.
    // The route cannot be enabled for local or production Supabase projects.
    if (AppConfig.qaPosSimulationEnabled) {
      return QaPosSimulationScreen(client: widget.client);
    }
    final ar = Localizations.localeOf(context).languageCode == 'ar';
    return StreamBuilder<void>(
      stream: gateway.changes,
      builder: (context, _) => FutureBuilder<Map<String, dynamic>>(
        future: access,
        builder: (context, snapshot) {
          if (!replaced && gateway.current && snapshot.hasData) {
            final data = snapshot.data!;
            // A paired cashier must always identify the employee with their
            // own PIN. The owner-controlled branch flag must never bypass or
            // hide sign-in when the active cashier roster is empty.
            if (!pinVerified) {
              return CashierPinEntryScreen(
                client: widget.client,
                onVerified: (token, _) {
                  widget.client.headers = {
                    ...widget.client.headers,
                    'x-cashier-pin-session': token,
                  };
                  if (mounted) {
                    setState(() {
                      pinVerified = true;
                    });
                  }
                },
                onLanguageChanged: widget.onLanguageChanged,
              );
            }
            return CashierInvoiceDraftScreen(
              gateway: gateway,
              branch: data['branch_id'].toString(),
              initialDraftId: activeDraftId,
              onPersistedDraftChanged: (draftId) {
                if (!mounted || activeDraftId == draftId) return;
                setState(() => activeDraftId = draftId);
              },
              onPinSessionRejected: () {
                final headers = Map<String, String>.from(widget.client.headers)
                  ..remove('x-cashier-pin-session');
                widget.client.headers = headers;
                if (mounted) setState(() => pinVerified = false);
              },
              onLanguageChanged: widget.onLanguageChanged,
            );
          }
          return Scaffold(
            appBar: AppBar(title: Text(ar ? 'نقطة البيع' : 'Point of sale')),
            body: Center(
              child: replaced || !gateway.current
                  ? Text(
                      ar
                          ? 'أعد تسجيل الدخول لفتح الكاشير.'
                          : 'Sign in again to open the cashier.',
                    )
                  : snapshot.hasError
                  ? Text(
                      ar ? 'تعذر فتح الكاشير. تحقق من صلاحية المركز والاتصال.' : 'Unable to open the cashier. Check centre access and connection.',
                    )
                  : const CircularProgressIndicator(),
            ),
          );
        },
      ),
    );
  }
}
