import 'owner_pos_layout.dart';
import 'catalog_media.dart';
import 'dropdown_options.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'owner_service_commission.dart';
import 'owner_tax_invoice_settings.dart';
import 'workflow.dart' show newOrderRequestId;

class OwnerCatalogGateway extends ServiceCommissionGateway
    implements OwnerCatalogMedia {
  @override
  Future<Uint8List?> pickImage() => pickAndPrepareCatalogImage();
  @override
  Future<String> uploadImage(String branch, String item, Uint8List bytes) =>
      uploadPreparedCatalogImage(client, branch, item, bytes, () => current);
  OwnerCatalogGateway(super.client);
  @override
  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> params,
  ) async {
    if (!current ||
        !const {
          'get_owner_catalog_items',
          'save_owner_catalog_item',
          'save_owner_catalog_item_with_vehicle_prices',
          'save_owner_vehicle_class',
          'owner_correct_vehicle_class',
          'get_owner_pos_catalog_layout',
          'save_owner_pos_catalog_layout',
          'attach_owner_catalog_image',
          'remove_owner_catalog_image',
          'count_inventory_stock',
        }.contains(name)) {
      throw StateError('Owner catalogue session unavailable');
    }
    final result = await client
        .rpc(name, params: params)
        .timeout(const Duration(seconds: 25));
    if (!current) throw StateError('Owner session changed');
    if (name == 'count_inventory_stock') return {'movement_id': result};
    final data = Map<String, dynamic>.from(result as Map);
    if (name == 'get_owner_catalog_items') {
      final items = List<Map<String, dynamic>>.from(data['items']);
      await enrichCatalogImages(client, items);
      data['items'] = items;
    }
    if (!current) throw StateError('Owner session changed');
    return data;
  }
}

class OwnerCatalogEditor extends StatefulWidget {
  const OwnerCatalogEditor({super.key, required this.gateway});
  final OwnerTaxGateway gateway;
  @override
  State<OwnerCatalogEditor> createState() => _OwnerCatalogEditorState();
}

class _OwnerCatalogEditorState extends State<OwnerCatalogEditor> {
  final scrollController = ScrollController();
  Map<String, dynamic>? data, pending, imagePending, stockPending;
  final items = <Map<String, dynamic>>[];
  String? selected, error, notice;
  Uint8List? stagedImageBytes;
  bool imageRemovalRequested = false, imageChangeReady = false;
  int? imageBaseVersion;
  String kind = 'service';
  bool enabled = true, published = false, busy = false, invalid = false;
  int epoch = 0;
  final fields = {
    for (final key in [
      'name',
      'name_en',
      'description',
      'description_en',
      'price',
      'duration_minutes',
      'staffing_units',
      'supplier_lead_time_days',
      'minimum_order_quantity',
      'category',
      'image_url',
      'reason',
      'stock_quantity',
      'stock_reason',
    ])
      key: TextEditingController(),
  };
  final vehiclePriceFields = <String, TextEditingController>{};
  final vehicleClassDialogControllers = <TextEditingController>[];
  StreamSubscription<void>? subscription;
  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;
  bool get editable =>
      !busy &&
      !invalid &&
      pending == null &&
      imagePending == null &&
      stockPending == null &&
      widget.gateway.current;
  String number(String s) =>
      s.trim().replaceAll('٫', '.').replaceAllMapped(RegExp('[٠-٩۰-۹]'), (m) {
        final c = m[0]!.codeUnitAt(0);
        return '${c >= 0x6f0 ? c - 0x6f0 : c - 0x660}';
      });
  Map<String, dynamic>? get row =>
      items.where((x) => x['item_id'] == selected).firstOrNull;
  @override
  void initState() {
    super.initState();
    subscription = widget.gateway.changes.listen((_) {
      epoch++;
      if (mounted) {
        setState(() {
          invalid = true;
          data = null;
          items.clear();
          pending = imagePending = null;
          stockPending = null;
          notice = null;
          for (final c in fields.values) {
            c.clear();
          }
        });
      }
    });
    unawaited(load());
  }

  @override
  void dispose() {
    epoch++;
    subscription?.cancel();
    for (final c in fields.values) {
      c.dispose();
    }
    for (final c in vehiclePriceFields.values) {
      c.dispose();
    }
    for (final c in vehicleClassDialogControllers) {
      c.dispose();
    }
    scrollController.dispose();
    super.dispose();
  }

  void _revealFeedback() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scrollController.hasClients) return;
      scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  void choose(String? id) {
    selected = id;
    final item = row;
    kind = item?['item_type'] ?? 'service';
    enabled = item?['is_active'] ?? true;
    published = item?['is_public'] ?? false;
    for (final key in fields.keys) {
      final fallback = switch (key) {
        'duration_minutes' => 60,
        'staffing_units' => 1,
        'supplier_lead_time_days' => 0,
        'minimum_order_quantity' => 1,
        'stock_quantity' => 0,
        _ => '',
      };
      fields[key]!.text = '${item?[key] ?? fallback}';
    }
    fields['reason']!.clear();
    fields['stock_reason']!.clear();
    stagedImageBytes = null;
    imageRemovalRequested = false;
    imageChangeReady = false;
    imageBaseVersion = null;
    final classes = List<Map<String, dynamic>>.from(
      data?['vehicle_classes'] ?? const [],
    ).where((x) => x['is_active'] == true).toList();
    final prices = Map<String, dynamic>.from(
      item?['vehicle_prices'] ?? const {},
    );
    for (final vehicleClass in classes) {
      final code = vehicleClass['class_code'] as String;
      vehiclePriceFields.putIfAbsent(code, TextEditingController.new);
      // A catalogue/base price is not an approved vehicle-class price. Keep
      // missing branch rates visibly blank so an owner must set each one.
      vehiclePriceFields[code]!.text = '${prices[code] ?? ''}';
    }
  }

  Future<void> load({bool more = false}) async {
    final generation = epoch;
    setState(() => busy = true);
    try {
      final result = await widget.gateway.call('get_owner_catalog_items', {
        'p_branch': data?['branch'],
        'p_after': more && items.isNotEmpty ? items.last['item_id'] : null,
      });
      if (!mounted || generation != epoch) return;
      setState(() {
        data = result;
        if (!more) items.clear();
        final incoming = uniqueDropdownRows(
          List<Map<String, dynamic>>.from(result['items']),
          'item_id',
        );
        final known = items
            .map((x) => x['item_id'])
            .whereType<String>()
            .toSet();
        items.addAll(incoming.where((x) => !known.contains(x['item_id'])));
        selected = validDropdownId(selected, items, 'item_id');
        if (!more) choose(selected);
        error = null;
      });
    } catch (_) {
      if (mounted && generation == epoch) {
        setState(
          () => error = t(
            'تعذر تحميل الكتالوج المسموح.',
            'Unable to load the authorized catalogue.',
          ),
        );
      }
    } finally {
      if (mounted && generation == epoch) setState(() => busy = false);
    }
  }

  Future<void> chooseCatalogImage() async {
    if (busy ||
        !widget.gateway.current ||
        widget.gateway is! OwnerCatalogMedia) {
      return;
    }
    final generation = epoch;
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final bytes = await (widget.gateway as OwnerCatalogMedia).pickImage();
      if (!mounted || generation != epoch || bytes == null) return;
      setState(() {
        stagedImageBytes = bytes;
        imagePending = null;
        imageRemovalRequested = false;
        imageChangeReady = selected != null && imageBaseVersion != null;
      });
    } catch (e) {
      if (mounted && generation == epoch) {
        setState(() => error = _friendlyImageError(e));
      }
    } finally {
      if (mounted && generation == epoch) setState(() => busy = false);
    }
  }

  Future<void> _persistImageChange({
    required String branch,
    required String item,
    required int expectedVersion,
  }) async {
    if (imagePending == null) {
      if (stagedImageBytes != null) {
        final path = await (widget.gateway as OwnerCatalogMedia).uploadImage(
          branch,
          item,
          stagedImageBytes!,
        );
        imagePending = {
          'rpc': 'attach_owner_catalog_image',
          'params': {
            'p_request': newOrderRequestId(),
            'p_branch': branch,
            'p_item': item,
            'p_expected_version': expectedVersion,
            'p_path': path,
            'p_reason': fields['reason']!.text.trim(),
          },
        };
      } else if (imageRemovalRequested) {
        imagePending = {
          'rpc': 'remove_owner_catalog_image',
          'params': {
            'p_request': newOrderRequestId(),
            'p_branch': branch,
            'p_item': item,
            'p_expected_version': expectedVersion,
            'p_reason': fields['reason']!.text.trim(),
          },
        };
      } else {
        return;
      }
    }
    await widget.gateway.call(
      imagePending!['rpc'] as String,
      Map<String, dynamic>.from(imagePending!['params'] as Map),
    );
    imagePending = null;
    stagedImageBytes = null;
    imageRemovalRequested = false;
    imageChangeReady = false;
    imageBaseVersion = null;
  }

  Future<void> removeCatalogImage() async {
    if (busy || !widget.gateway.current) return;
    setState(() {
      stagedImageBytes = null;
      error = null;
      notice = null;
      imagePending = null;
      fields['image_url']!.clear();
      if (row?['image_version'] is num) {
        imageRemovalRequested = true;
        imageBaseVersion = (row!['image_version'] as num).toInt();
        imageChangeReady = false;
      } else {
        imageRemovalRequested = false;
      }
    });
  }

  Future<void> retryImageChange() async {
    if (busy || !widget.gateway.current || selected == null || data == null) {
      return;
    }
    final generation = epoch;
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      await _persistImageChange(
        branch: '${data!['branch']}',
        item: selected!,
        expectedVersion:
            imageBaseVersion ?? (row?['image_version'] as num?)?.toInt() ?? 0,
      );
      if (!mounted || generation != epoch) return;
      setState(() {
        error = null;
        notice = t(
          'تم حفظ الصورة وربطها بالكتالوج.',
          'Image change was saved.',
        );
      });
    } catch (e) {
      if (mounted && generation == epoch) {
        setState(() {
          error = _friendlyImageError(e);
          imageChangeReady = true;
        });
      }
    } finally {
      if (mounted && generation == epoch) setState(() => busy = false);
    }
    if (mounted && generation == epoch && !imageChangeReady && error == null) {
      await load();
    }
  }

  String _friendlyImageError(Object error) {
    final code = error is PostgrestException ? error.code : null;
    if (code == '42501') {
      return t(
        'لا تسمح صلاحية المالك برفع صورة لهذا الفرع أو العنصر.',
        'The owner session cannot upload an image for this branch or item.',
      );
    }
    if (code == '40001') {
      return t(
        'تغيرت الصورة بعد تحميلها. أعد تحميل العنصر ثم اختر الصورة مجددًا.',
        'The image changed after loading. Reload the item and choose the image again.',
      );
    }
    if (error is FormatException) {
      return t(
        'الصورة غير صالحة أو أكبر من الحد المسموح. اختر JPG أو PNG حتى 8 ميجابايت.',
        'Invalid or oversized image. Choose a JPG or PNG up to 8 MB.',
      );
    }
    return t(
      'حُفظ العنصر، لكن تعذر تأكيد ربط الصورة. بياناتك محفوظة؛ أعد محاولة الصورة نفسها.',
      'The item was saved, but the image change was not confirmed. Your data is preserved; retry the image change.',
    );
  }

  void _clearStagedImage() {
    setState(() {
      stagedImageBytes = null;
      imagePending = null;
      imageRemovalRequested = false;
      imageChangeReady = false;
      imageBaseVersion = null;
      error = null;
      notice = null;
    });
  }

  Future<void> save() async {
    if (!widget.gateway.current || busy || invalid) return;
    _revealFeedback();
    final generation = epoch;
    final arabicName = fields['name']!.text.trim();
    final englishName = fields['name_en']!.text.trim();
    final basePrice = num.tryParse(number(fields['price']!.text));
    final duration = int.tryParse(number(fields['duration_minutes']!.text));
    final staffingUnits = kind == 'service'
        ? int.tryParse(number(fields['staffing_units']!.text))
        : null;
    final supplierLeadTime = kind == 'product'
        ? int.tryParse(number(fields['supplier_lead_time_days']!.text))
        : null;
    final minimumOrder = kind == 'product'
        ? int.tryParse(number(fields['minimum_order_quantity']!.text))
        : null;
    final reason = fields['reason']!.text.trim();
    final existingStock = int.tryParse('${row?['stock_quantity'] ?? 0}') ?? 0;
    final expectedImageVersion = (row?['image_version'] as num?)?.toInt() ?? 0;
    final requestedStock = kind == 'product'
        ? int.tryParse(number(fields['stock_quantity']!.text))
        : null;
    if (arabicName.isEmpty || englishName.isEmpty) {
      setState(() {
        error = t(
          'أدخل الاسم بالعربية والإنجليزية.',
          'Enter both Arabic and English names.',
        );
        notice = null;
      });
      return;
    }
    if (basePrice == null ||
        !basePrice.isFinite ||
        basePrice < 0 ||
        duration == null ||
        duration < 1 ||
        duration > 1440) {
      setState(() {
        error = t(
          'راجع السعر والمدة المدخلين.',
          'Check the entered price and duration.',
        );
        notice = null;
      });
      return;
    }
    if (kind == 'service') {
      final missing = <String>[];
      for (final vehicleClass in List<Map<String, dynamic>>.from(
        data?['vehicle_classes'] ?? const [],
      ).where((x) => x['is_active'] == true)) {
        final code = '${vehicleClass['class_code']}';
        final parsed = num.tryParse(
          number(vehiclePriceFields[code]?.text ?? ''),
        );
        if (parsed == null ||
            !parsed.isFinite ||
            parsed < 0 ||
            parsed * 100 != (parsed * 100).roundToDouble()) {
          missing.add(
            '${ar ? vehicleClass['name_ar'] : vehicleClass['name_en']}',
          );
        }
      }
      if (missing.isNotEmpty) {
        setState(() {
          error = t(
            'لا يمكن حفظ الخدمة أو تفعيلها قبل إدخال سعر صحيح لكل فئة نشطة: ${missing.join('، ')}.',
            'This service cannot be saved or activated until each active vehicle class has an explicit valid price: ${missing.join(', ')}.',
          );
          notice = null;
        });
        return;
      }
    }
    if ((kind == 'service' &&
            (staffingUnits == null ||
                staffingUnits < 1 ||
                staffingUnits > 50)) ||
        (kind == 'product' &&
            (supplierLeadTime == null ||
                supplierLeadTime < 0 ||
                supplierLeadTime > 365 ||
                minimumOrder == null ||
                minimumOrder < 1 ||
                minimumOrder > 1000000))) {
      setState(() {
        error = t(
          'راجع عدد العمال أو بيانات مهلة التوريد والحد الأدنى للطلب.',
          'Check the staffing count, supplier lead time, and minimum order quantity.',
        );
        notice = null;
      });
      return;
    }
    if (reason.length < 5) {
      setState(() {
        error = t(
          'اكتب سبب التعديل (5 أحرف على الأقل).',
          'Enter a reason (at least 5 characters).',
        );
        notice = null;
      });
      return;
    }
    if (kind == 'product' &&
        (requestedStock == null ||
            requestedStock < 0 ||
            requestedStock > 10000000)) {
      setState(() {
        error = t(
          'أدخل رصيدًا صحيحًا بين صفر و10,000,000.',
          'Enter a valid stock count between 0 and 10,000,000.',
        );
        notice = null;
      });
      return;
    }
    if (kind == 'product' &&
        requestedStock != existingStock &&
        fields['stock_reason']!.text.trim().length < 5) {
      setState(() {
        error = t(
          'اكتب سبب الجرد الفعلي (5 أحرف على الأقل).',
          'Enter a physical count reason (at least 5 characters).',
        );
        notice = null;
      });
      return;
    }
    setState(() {
      error = null;
      notice = null;
      busy = true;
    });
    try {
      pending ??= Map<String, dynamic>.from(
        jsonDecode(
          jsonEncode({
            'p_request': newOrderRequestId(),
            'p_branch': data!['branch'],
            'p_item': selected,
            'p_expected_revision': row?['revision'],
            'p_spec': {
              'item_type': kind,
              'name': arabicName,
              'name_en': englishName,
              'description': fields['description']!.text.trim().isEmpty
                  ? null
                  : fields['description']!.text.trim(),
              'description_en': fields['description_en']!.text.trim().isEmpty
                  ? null
                  : fields['description_en']!.text.trim(),
              'price': basePrice,
              'duration_minutes': duration,
              'staffing_units': staffingUnits,
              'supplier_lead_time_days': supplierLeadTime,
              'minimum_order_quantity': minimumOrder,
              'category': fields['category']!.text.trim().isEmpty
                  ? null
                  : fields['category']!.text.trim(),
              'image_url': fields['image_url']!.text.trim().isEmpty
                  ? null
                  : fields['image_url']!.text.trim(),
              'is_active': enabled,
              'is_public': published,
            },
            'p_reason': fields['reason']!.text.trim(),
          }),
        ),
      );
      final payload = pending!;
      final prices = kind == 'service'
          ? List<Map<String, dynamic>>.from(data!['vehicle_classes'])
                .where((x) => x['is_active'] == true)
                .map<Map<String, dynamic>>(
                  (x) => {
                    'class_code': x['class_code'],
                    'price': num.parse(
                      number(vehiclePriceFields[x['class_code']]!.text),
                    ),
                  },
                )
                .toList()
          : <Map<String, dynamic>>[];
      final request = <String, dynamic>{...payload, 'p_vehicle_prices': prices};
      pending = Map<String, dynamic>.from(
        jsonDecode(jsonEncode(request)) as Map,
      );
      final result = await widget.gateway.call(
        'save_owner_catalog_item_with_vehicle_prices',
        pending!,
      );
      if (!mounted || generation != epoch) return;
      if (result['item_id'] is! String || result['revision'] is! String) {
        throw StateError('Invalid catalogue receipt');
      }
      selected = result['item_id'];
      pending = null;
      error = null;
      notice = t('تأكد حفظ بيانات الكتالوج.', 'Catalogue save was confirmed.');
      final hasImageChange =
          stagedImageBytes != null ||
          imageRemovalRequested ||
          imagePending != null;
      if (hasImageChange) {
        imageBaseVersion = expectedImageVersion;
        imageChangeReady = true;
        try {
          await _persistImageChange(
            branch: '${data!['branch']}',
            item: result['item_id'] as String,
            expectedVersion: expectedImageVersion,
          );
          if (error == null) {
            notice = t(
              'تم حفظ بيانات الكتالوج والصورة.',
              'Catalogue details and image were saved.',
            );
          }
        } catch (e) {
          error = _friendlyImageError(e);
          notice = null;
          imageChangeReady = true;
        }
      }
      if (kind == 'product' &&
          requestedStock != null &&
          requestedStock != existingStock) {
        stockPending ??= {
          'p_request': newOrderRequestId(),
          'p_item': result['item_id'],
          'p_count': requestedStock,
          'p_reason': fields['stock_reason']!.text.trim(),
        };
        try {
          final receipt = await widget.gateway.call(
            'count_inventory_stock',
            stockPending!,
          );
          if (receipt['movement_id'] == null) {
            throw StateError('Missing inventory receipt');
          }
          stockPending = null;
          notice = t(
            'تم حفظ المنتج ورصيد المخزون في سجل الجرد.',
            'Product and stock were saved in the inventory ledger.',
          );
        } catch (_) {
          if (mounted && generation == epoch) {
            error = t(
              'حُفظ المنتج، لكن تعذر تأكيد رصيد المخزون. أعد محاولة نفس حركة الجرد.',
              'Product saved, but stock was not confirmed. Retry the same stock-count request.',
            );
            notice = null;
          }
        }
      }
    } catch (e) {
      if (mounted && generation == epoch) {
        if (e is FormatException ||
            e is PostgrestException &&
                RegExp(r'^(22|23|40|42|55|P0)[0-9A-Z]{3}$')
                    .hasMatch(e.code ?? '')) {
          pending = null;
        }
        notice = null;
        error = _friendlySaveError(e);
      }
    } finally {
      if (mounted && generation == epoch) setState(() => busy = false);
    }
    if (mounted && generation == epoch && pending == null && error == null) {
      await load();
    }
  }

  Future<void> toggleCatalogItemStatus(Map<String, dynamic> item) async {
    if (!editable) return;
    final wasActive = item['is_active'] == true;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _CatalogStatusDialog(
        title: wasActive
            ? t('إيقاف الخدمة أو المنتج', 'Deactivate catalogue item')
            : t('إعادة تفعيل الخدمة أو المنتج', 'Reactivate catalogue item'),
        description: t(
          'سيبقى السجل والفواتير السابقة محفوظة. اكتب سبب التغيير (5 أحرف على الأقل).',
          'The record and prior invoices stay preserved. Enter a reason (at least 5 characters).',
        ),
        reasonLabel: t('سبب التغيير', 'Reason for change'),
        cancelLabel: t('إلغاء', 'Cancel'),
        confirmLabel: wasActive
            ? t('إيقاف', 'Deactivate')
            : t('تفعيل', 'Reactivate'),
      ),
    );
    if (!mounted || result?['confirmed'] != true) return;
    final auditReason = '${result?['reason'] ?? ''}'.trim();
    if (auditReason.length < 5) {
      setState(() {
        error = t(
          'اكتب سبب التغيير (5 أحرف على الأقل).',
          'Enter a reason (at least 5 characters).',
        );
        notice = null;
      });
      return;
    }
    setState(() {
      choose(item['item_id'] as String);
      enabled = !wasActive;
      fields['reason']!.text = auditReason;
    });
    await save();
  }

  String _friendlySaveError(Object error) {
    final code = error is PostgrestException ? error.code : null;
    if (code == '42501') {
      return t(
        'هذه العملية متاحة للمالك فقط في هذا الفرع.',
        'Only the branch owner can edit this catalogue.',
      );
    }
    if (code == '40001') {
      return t(
        'تغيرت بيانات الخدمة أو المنتج. أعد تحميلها قبل الحفظ.',
        'This item changed elsewhere. Reload it before saving.',
      );
    }
    if (code == '22023' ||
        code?.startsWith('22') == true ||
        code?.startsWith('23') == true) {
      return t(
        'راجع الاسمَين والسعر والمدة وسبب التعديل وأسعار فئات السيارة.',
        'Check both names, price, duration, reason, and each vehicle-class price.',
      );
    }
    return t(
      'تعذر تأكيد الحفظ. بقيت البيانات المدخلة؛ تحقق من الاتصال والصلاحية ثم أعد المحاولة.',
      'Save could not be confirmed. Your entries are preserved; check connection and access, then retry.',
    );
  }

  Future<void> retryStockCount() async {
    final request = stockPending;
    if (request == null || busy || !widget.gateway.current) return;
    final generation = epoch;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final receipt = await widget.gateway.call(
        'count_inventory_stock',
        request,
      );
      if (receipt['movement_id'] == null) {
        throw StateError('Missing inventory receipt');
      }
      if (!mounted || generation != epoch) return;
      stockPending = null;
      notice = t('تم تأكيد حفظ رصيد المخزون.', 'Stock count was confirmed.');
    } catch (_) {
      if (mounted && generation == epoch) {
        error = t(
          'تعذر تأكيد الجرد. بقي الطلب نفسه محفوظًا لإعادة المحاولة.',
          'Stock count could not be confirmed. The same request is ready to retry.',
        );
      }
    } finally {
      if (mounted && generation == epoch) setState(() => busy = false);
    }
    if (mounted &&
        generation == epoch &&
        stockPending == null &&
        error == null) {
      await load();
    }
  }

  Future<void> addVehicleClass() async {
    if (!editable || !widget.gateway.current) return;
    final code = TextEditingController();
    final arabic = TextEditingController();
    final english = TextEditingController();
    final auditReason = TextEditingController(text: fields['reason']!.text);
    vehicleClassDialogControllers.addAll([code, arabic, english, auditReason]);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(t('إضافة فئة سيارة', 'Add vehicle class')),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    key: const ValueKey('owner_vehicle_class_code'),
                    controller: code,
                    onChanged: (_) => setDialogState(() {}),
                    decoration: InputDecoration(
                      labelText: t(
                        'رمز ثابت (مثل pickup)',
                        'Stable code (e.g. pickup)',
                      ),
                      floatingLabelBehavior: FloatingLabelBehavior.always,
                    ),
                  ),
                  TextField(
                    key: const ValueKey('owner_vehicle_class_name_ar'),
                    controller: arabic,
                    onChanged: (_) => setDialogState(() {}),
                    decoration: InputDecoration(
                      labelText: t('الاسم بالعربية', 'Arabic name'),
                      floatingLabelBehavior: FloatingLabelBehavior.always,
                    ),
                  ),
                  TextField(
                    key: const ValueKey('owner_vehicle_class_name_en'),
                    controller: english,
                    onChanged: (_) => setDialogState(() {}),
                    decoration: InputDecoration(
                      labelText: t('الاسم بالإنجليزية', 'English name'),
                      floatingLabelBehavior: FloatingLabelBehavior.always,
                    ),
                  ),
                  TextField(
                    key: const ValueKey('owner_vehicle_class_reason'),
                    controller: auditReason,
                    onChanged: (_) => setDialogState(() {}),
                    decoration: InputDecoration(
                      labelText: t(
                        'سبب تعديل لا يقل عن 5 أحرف',
                        'Audit reason (at least 5 characters)',
                      ),
                      floatingLabelBehavior: FloatingLabelBehavior.always,
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(t('إلغاء', 'Cancel')),
            ),
            FilledButton(
              key: const ValueKey('owner_vehicle_class_continue'),
              onPressed:
                  RegExp(r'^[a-z][a-z0-9_]{1,39}$')
                          .hasMatch(code.text.trim().toLowerCase()) &&
                      arabic.text.trim().isNotEmpty &&
                      english.text.trim().isNotEmpty &&
                      auditReason.text.trim().length >= 5
                  ? () => Navigator.pop(dialogContext, true)
                  : null,
              child: Text(t('حفظ الفئة', 'Save class')),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted || !widget.gateway.current) {
      return;
    }
    _revealFeedback();
    final id = newOrderRequestId();
    final generation = epoch;
    setState(() => busy = true);
    try {
      await widget.gateway.call('save_owner_vehicle_class', {
        'p_request': id,
        'p_code': code.text.trim().toLowerCase(),
        'p_name_ar': arabic.text.trim(),
        'p_name_en': english.text.trim(),
        'p_active': true,
        'p_reason': auditReason.text.trim(),
      });
      if (mounted && generation == epoch) {
        error = null;
        notice = t(
          'تم حفظ فئة السيارة بنجاح.',
          'Vehicle class saved successfully.',
        );
      }
    } catch (e) {
      if (mounted && generation == epoch) {
        notice = null;
        error = e is PostgrestException && e.code == '42501'
            ? t(
                'تحتاج إلى جلسة مالك نشطة لهذا الفرع.',
                'An active owner session for this branch is required.',
              )
            : t(
                'تعذر حفظ الفئة. تحقق من الرمز والأسماء وسبب التعديل (5 أحرف على الأقل).',
                'Could not save the class. Check the code, names, and audit reason (at least 5 characters).',
              );
      }
    } finally {
      if (mounted && generation == epoch) setState(() => busy = false);
    }
    if (mounted && generation == epoch && error == null) await load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        t('الكتالوج الموحد والأسعار', 'Unified catalogue and prices'),
      ),
    ),
    body: invalid
        ? Center(child: Text(t('أعد تسجيل الدخول.', 'Sign in again.')))
        : ListView(
            controller: scrollController,
            padding: const EdgeInsets.all(16),
            children: [
              if (busy) const LinearProgressIndicator(),
              if (error != null) Text(error!),
              if (notice != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    notice!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
              Text(
                t(
                  'تعديلات الكتالوج تؤثر في المبيعات الجديدة فقط. المخزون يُدار من حركات المخزون، والفواتير الصادرة لا تتغير.',
                  'Catalogue edits affect new sales only. Stock is managed through inventory movements; issued invoices stay unchanged.',
                ),
              ),
              if (data != null) ...[
                OutlinedButton(
                  onPressed: editable
                      ? () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => OwnerPosLayoutEditor(
                              gateway: widget.gateway,
                              branch: data!['branch'] as String,
                            ),
                          ),
                        )
                      : null,
                  child: Text(
                    t(
                      'تصنيفات الكاشير وترتيب الأزرار',
                      'Cashier categories and button order',
                    ),
                  ),
                ),
                if (items.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    t(
                      'الخدمات والمنتجات الحالية',
                      'Existing services and products',
                    ),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  for (final item in items)
                    ListTile(
                      key: ValueKey('owner_catalog_row_${item['item_id']}'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${ar ? item['name'] : item['name_en'] ?? item['name']}',
                      ),
                      subtitle: Text(_catalogItemSummary(item)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            key: ValueKey(
                              'owner_catalog_edit_${item['item_id']}',
                            ),
                            tooltip: t('تعديل', 'Edit'),
                            onPressed: editable
                                ? () => setState(
                                    () => choose(item['item_id'] as String),
                                  )
                                : null,
                            icon: const Icon(Icons.edit_outlined, size: 18),
                          ),
                          IconButton(
                            key: ValueKey(
                              'owner_catalog_status_${item['item_id']}',
                            ),
                            tooltip: item['is_active'] == true
                                ? t('إيقاف', 'Deactivate')
                                : t('إعادة التفعيل', 'Reactivate'),
                            onPressed: editable
                                ? () => toggleCatalogItemStatus(item)
                                : null,
                            icon: Icon(
                              item['is_active'] == true
                                  ? Icons.pause_circle_outline
                                  : Icons.play_circle_outline,
                              size: 18,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                DropdownButtonFormField<String>(
                  key: ValueKey('owner_catalog_$selected'),
                  initialValue: selected ?? '',
                  isExpanded: true,
                  items: [
                    DropdownMenuItem(
                      value: '',
                      child: Text(
                        t('إضافة خدمة أو منتج', 'Add service or product'),
                      ),
                    ),
                    for (final x in items)
                      DropdownMenuItem(
                        value: x['item_id'] as String,
                        child: Text(
                          '${ar ? x['name'] : x['name_en'] ?? x['name']}',
                        ),
                      ),
                  ],
                  onChanged: editable
                      ? (v) => setState(() => choose(v == '' ? null : v))
                      : null,
                ),
                if (data!['has_more'] == true)
                  TextButton(
                    onPressed: editable ? () => load(more: true) : null,
                    child: Text(t('تحميل المزيد', 'Load more')),
                  ),
                DropdownButtonFormField<String>(
                  key: ValueKey('owner_kind_${selected}_$kind'),
                  initialValue: kind,
                  isExpanded: true,
                  items: [
                    DropdownMenuItem(
                      value: 'service',
                      child: Text(t('خدمة', 'Service')),
                    ),
                    DropdownMenuItem(
                      value: 'product',
                      child: Text(t('منتج', 'Product')),
                    ),
                  ],
                  onChanged: editable && selected == null
                      ? (v) => setState(() => kind = v!)
                      : null,
                ),
                for (final field in [
                  ('name', 'الاسم بالعربية', 'Arabic name'),
                  ('name_en', 'الاسم بالإنجليزية', 'English name'),
                  ('description', 'الوصف بالعربية', 'Arabic description'),
                  (
                    'description_en',
                    'الوصف بالإنجليزية',
                    'English description',
                  ),
                  ('price', 'السعر بالجنيه المصري', 'Price in EGP'),
                  ('duration_minutes', 'المدة بالدقائق', 'Duration in minutes'),
                  if (kind == 'service')
                    (
                      'staffing_units',
                      'العمال المطلوبون بالتزامن',
                      'Workers needed concurrently',
                    ),
                  if (kind == 'product') ...[
                    (
                      'supplier_lead_time_days',
                      'مهلة التوريد بالأيام',
                      'Supplier lead time (days)',
                    ),
                    (
                      'minimum_order_quantity',
                      'الحد الأدنى لكمية الطلب',
                      'Minimum order quantity',
                    ),
                  ],
                  ('category', 'وصف التصنيف', 'Category description'),
                  (
                    'image_url',
                    'رابط صورة خارجي اختياري HTTPS',
                    'Optional external image URL (HTTPS)',
                  ),
                  ('reason', 'سبب التعديل', 'Reason for change'),
                ])
                  TextField(
                    key: ValueKey('owner_catalog_${field.$1}'),
                    controller: fields[field.$1],
                    onChanged: (_) => setState(() {}),
                    enabled: editable,
                    maxLines:
                        const [
                          'description',
                          'description_en',
                        ].contains(field.$1)
                        ? 3
                        : 1,
                    keyboardType:
                        const [
                          'price',
                          'duration_minutes',
                          'staffing_units',
                          'supplier_lead_time_days',
                          'minimum_order_quantity',
                        ].contains(field.$1)
                        ? TextInputType.number
                        : TextInputType.text,
                    decoration: InputDecoration(
                      labelText: t(field.$2, field.$3),
                      helperText: field.$1 == 'image_url'
                          ? t(
                              'اختياري؛ يمكنك اختيار صورة من الهاتف أو الكمبيوتر أدناه.',
                              'Optional; choose a photo from your device below.',
                            )
                          : null,
                      floatingLabelBehavior: FloatingLabelBehavior.always,
                      alignLabelWithHint: true,
                      contentPadding: const EdgeInsetsDirectional.fromSTEB(
                        14,
                        20,
                        14,
                        14,
                      ),
                    ),
                  ),
                if (kind == 'service') ...[
                  const SizedBox(height: 12),
                  Text(
                    t(
                      'أسعار الخدمة حسب نوع السيارة (ج.م)',
                      'Service prices by vehicle class (EGP)',
                    ),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  OutlinedButton.icon(
                    onPressed: editable ? addVehicleClass : null,
                    icon: const Icon(Icons.add),
                    label: Text(
                      t(
                        'إضافة فئة من إعدادات المالك',
                        'Add a class in owner settings',
                      ),
                    ),
                  ),
                  Text(
                    t(
                      'السعر العام لا يُستخدم تلقائيًا لفئات السيارات. أدخل سعرًا صريحًا لكل فئة نشطة؛ لا يُحفظ أو يُفعّل أي سعر ناقص.',
                      'The catalogue price is never copied into vehicle classes. Enter an explicit price for every active class; incomplete service pricing cannot be saved or activated.',
                    ),
                  ),
                  for (final vehicleClass in List<Map<String, dynamic>>.from(
                    data!['vehicle_classes'] ?? const [],
                  ).where((x) => x['is_active'] == true))
                    TextField(
                      key: ValueKey(
                        'owner_vehicle_price_${vehicleClass['class_code']}',
                      ),
                      controller: vehiclePriceFields.putIfAbsent(
                        vehicleClass['class_code'] as String,
                        TextEditingController.new,
                      ),
                      enabled: editable,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText:
                            '${ar ? vehicleClass['name_ar'] : vehicleClass['name_en']} · EGP',
                        floatingLabelBehavior: FloatingLabelBehavior.always,
                        contentPadding: const EdgeInsetsDirectional.fromSTEB(
                          14,
                          20,
                          14,
                          14,
                        ),
                      ),
                    ),
                ],
                if (kind == 'product') ...[
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('owner_catalog_stock_quantity'),
                    controller: fields['stock_quantity'],
                    enabled: editable,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: t(
                        'الرصيد المعدود فعليًا',
                        'Physical stock count',
                      ),
                      helperText: t(
                        'يُحفظ عبر سجل الجرد، وليس كتعديل مباشر على المخزون.',
                        'Saved through the inventory ledger, not as a direct stock edit.',
                      ),
                    ),
                  ),
                  TextField(
                    key: const ValueKey('owner_catalog_stock_reason'),
                    controller: fields['stock_reason'],
                    enabled: editable,
                    decoration: InputDecoration(
                      labelText: t(
                        'سبب الجرد الفعلي',
                        'Reason for stock count',
                      ),
                    ),
                  ),
                  if (stockPending != null)
                    FilledButton.icon(
                      key: const ValueKey('owner_catalog_retry_stock'),
                      onPressed: busy ? null : retryStockCount,
                      icon: const Icon(Icons.inventory_2_outlined, size: 18),
                      label: Text(
                        t('إعادة محاولة حفظ المخزون', 'Retry stock save'),
                      ),
                    ),
                ],
                if (widget.gateway is OwnerCatalogMedia) ...[
                  Text(
                    t(
                      'اختر JPG/PNG حتى 8 ميجابايت قبل الحفظ؛ تظهر المعاينة ثم تُنقّى الصورة وتُرفع إلى مخزن خاص بعد إنشاء العنصر.',
                      'Choose a JPG/PNG up to 8 MB before saving. Preview it here; it is sanitized and uploaded to private storage after the item is created.',
                    ),
                  ),
                  if (stagedImageBytes != null)
                    Image.memory(
                      stagedImageBytes!,
                      key: const ValueKey('owner_catalog_staged_image_preview'),
                      height: 180,
                      fit: BoxFit.contain,
                    )
                  else if (!imageRemovalRequested &&
                      (row?['image_display_url'] is String ||
                          fields['image_url']!.text.trim().startsWith(
                            'https://',
                          )))
                    Image.network(
                      '${row?['image_display_url'] ?? fields['image_url']!.text.trim()}',
                      key: const ValueKey('owner_catalog_saved_image_preview'),
                      height: 180,
                      fit: BoxFit.contain,
                      errorBuilder: (_, error, stack) =>
                          const Icon(Icons.image_not_supported_outlined),
                    ),
                  if (imageRemovalRequested)
                    Text(
                      t(
                        'ستُزال الصورة من العنصر عند حفظ التغيير؛ وتبقى النسخة التاريخية الخاصة محفوظة في سجل الصور.',
                        'The image will be detached when saved; its private historical copy stays in the image audit history.',
                      ),
                    ),
                  OutlinedButton.icon(
                    key: const ValueKey('owner_catalog_pick_image'),
                    onPressed: editable ? chooseCatalogImage : null,
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    label: Text(
                      stagedImageBytes != null ||
                              row?['image_display_url'] is String ||
                              fields['image_url']!.text.trim().isNotEmpty
                          ? t('تغيير الصورة', 'Change image')
                          : t('اختيار صورة', 'Choose image'),
                    ),
                  ),
                  if (stagedImageBytes != null ||
                      row?['image_version'] is num ||
                      fields['image_url']!.text.trim().isNotEmpty)
                    OutlinedButton.icon(
                      key: const ValueKey('owner_catalog_remove_image'),
                      onPressed: editable
                          ? (stagedImageBytes != null
                                ? _clearStagedImage
                                : removeCatalogImage)
                          : null,
                      icon: const Icon(Icons.delete_outline),
                      label: Text(t('إزالة الصورة', 'Remove image')),
                    ),
                  if (imageChangeReady || imagePending != null)
                    FilledButton.icon(
                      key: const ValueKey('owner_catalog_retry_image'),
                      onPressed: busy || !widget.gateway.current
                          ? null
                          : retryImageChange,
                      icon: const Icon(Icons.refresh),
                      label: Text(
                        t('إعادة محاولة الصورة', 'Retry image change'),
                      ),
                    ),
                ],
                SwitchListTile(
                  title: Text(t('نشط في الكاشير', 'Active in cashier')),
                  value: enabled,
                  onChanged: editable
                      ? (v) => setState(() => enabled = v)
                      : null,
                ),
                SwitchListTile(
                  title: Text(t('منشور للعملاء', 'Published to customers')),
                  value: published,
                  onChanged: editable
                      ? (v) => setState(() => published = v)
                      : null,
                ),
                FilledButton(
                  key: const ValueKey('owner_catalog_save'),
                  onPressed: editable
                      ? (imageChangeReady ? retryImageChange : save)
                      : null,
                  child: Text(
                    imageChangeReady
                        ? t('إعادة محاولة الصورة', 'Retry image change')
                        : t('حفظ الكتالوج', 'Save catalogue'),
                  ),
                ),
                if (pending != null)
                  FilledButton(
                    onPressed: busy ? null : save,
                    child: Text(t('إعادة نفس الطلب', 'Retry same request')),
                  ),
                OutlinedButton(
                  onPressed: editable ? () => load() : null,
                  child: Text(t('إعادة تحميل', 'Reload')),
                ),
              ],
            ],
          ),
  );

  String _catalogItemSummary(Map<String, dynamic> item) {
    final kindLabel = item['item_type'] == 'service'
        ? t('خدمة', 'Service')
        : t('منتج', 'Product');
    final activeLabel = item['is_active'] == true
        ? t('نشط', 'Active')
        : t('متوقف', 'Inactive');
    final parts = <String>['$kindLabel · ${item['price']} EGP · $activeLabel'];
    if (item['item_type'] == 'service') {
      final prices = Map<String, dynamic>.from(
        item['vehicle_prices'] ?? const {},
      );
      final missing = List<Map<String, dynamic>>.from(
        data?['vehicle_classes'] ?? const [],
      ).where((c) => c['is_active'] == true && prices[c['class_code']] == null);
      final missingNames = missing
          .map((c) => '${ar ? c['name_ar'] : c['name_en']}')
          .toList();
      if (missingNames.isNotEmpty) {
        parts.add(
          t(
            'سعر مفقود: ${missingNames.join('، ')}',
            'Missing class price: ${missingNames.join(', ')}',
          ),
        );
      }
    }
    return parts.join(' · ');
  }
}

class _CatalogStatusDialog extends StatefulWidget {
  const _CatalogStatusDialog({
    required this.title,
    required this.description,
    required this.reasonLabel,
    required this.cancelLabel,
    required this.confirmLabel,
  });

  final String title, description, reasonLabel, cancelLabel, confirmLabel;

  @override
  State<_CatalogStatusDialog> createState() => _CatalogStatusDialogState();
}

class _CatalogStatusDialogState extends State<_CatalogStatusDialog> {
  final reason = TextEditingController();

  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.description),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('owner_catalog_status_reason'),
          controller: reason,
          autofocus: true,
          decoration: InputDecoration(labelText: widget.reasonLabel),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(widget.cancelLabel),
      ),
      FilledButton(
        key: const ValueKey('owner_catalog_status_confirm'),
        onPressed: () => Navigator.pop(context, {
          'confirmed': true,
          'reason': reason.text.trim(),
        }),
        child: Text(widget.confirmLabel),
      ),
    ],
  );
}
