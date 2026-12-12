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
  Future<Uint8List?> pickImage() => pickCatalogImage();

  @override
  Future<String> uploadImage(
    String branch,
    String item,
    Uint8List bytes,
    String path,
  ) => uploadPreparedCatalogImage(
    client,
    branch,
    item,
    bytes,
    path,
    () => current,
  );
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
  Map<String, dynamic>? data, pending, imagePending, stockPending;
  final items = <Map<String, dynamic>>[];
  Uint8List? imageSelection;
  String? selected, error, notice;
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
          imageSelection = null;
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
    super.dispose();
  }

  void choose(String? id) {
    if (selected != id) {
      imageSelection = null;
      imagePending = null;
    }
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

  Future<void> uploadImage() async {
    if (busy ||
        !widget.gateway.current ||
        pending != null ||
        widget.gateway is! OwnerCatalogMedia) {
      return;
    }
    final item = selected ?? imagePending?['p_item'] as String?;
    if (item == null || imageSelection == null) {
      if (imagePending != null) return;
      await pickCatalogImage();
      return;
    }
    if (fields['reason']!.text.trim().length < 5) {
      setState(() {
        error = t(
          'اكتب سبب التعديل (5 أحرف على الأقل) قبل ربط الصورة.',
          'Enter a reason (at least 5 characters) before attaching the image.',
        );
        notice = null;
      });
      return;
    }
    final generation = epoch;
    setState(() => busy = true);
    try {
      await _persistSelectedImage(item, generation);
      if (!mounted || generation != epoch) return;
      error = null;
      notice = t(
        'تم رفع الصورة وربطها بالكتالوج.',
        'Image uploaded and attached.',
      );
    } catch (e) {
      if (mounted && generation == epoch) {
        error = t(
          'تعذر رفع الصورة أو ربطها. بقيت الصورة والطلب نفسه لإعادة المحاولة.',
          'Unable to upload or attach the image. The selected image and same request are retained for retry.',
        );
        notice = null;
      }
    } finally {
      if (mounted && generation == epoch) setState(() => busy = false);
    }
    if (mounted &&
        generation == epoch &&
        imagePending == null &&
        error == null) {
      await load();
    }
  }

  Future<void> pickCatalogImage() async {
    if (busy ||
        invalid ||
        pending != null ||
        imagePending != null ||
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
      final selectedBytes = await (widget.gateway as OwnerCatalogMedia)
          .pickImage();
      if (!mounted || generation != epoch || selectedBytes == null) return;
      imageSelection = selectedBytes;
      notice = selected == null
          ? t(
              'تمت معاينة الصورة. احفظ العنصر لرفعها وربطها بأمان.',
              'Image preview is ready. Save the item to upload and attach it securely.',
            )
          : t(
              'تمت معاينة الصورة. اضغط رفع الصورة لربطها بالعنصر.',
              'Image preview is ready. Press upload to attach it to this item.',
            );
    } catch (_) {
      if (mounted && generation == epoch) {
        error = t(
          'تعذر قراءة الصورة. اختر JPG أو PNG بحجم أقل من 8 ميجابايت.',
          'Unable to read the image. Choose a JPG or PNG under 8 MB.',
        );
        notice = null;
      }
    } finally {
      if (mounted && generation == epoch) setState(() => busy = false);
    }
  }

  Future<void> _persistSelectedImage(String item, int generation) async {
    final bytes = imageSelection;
    if (bytes == null) return;
    final branch = data!['branch'] as String;
    final media = widget.gateway as OwnerCatalogMedia;
    imagePending ??= {
      'p_request': newOrderRequestId(),
      'p_branch': branch,
      'p_item': item,
      'p_expected_version': row?['image_version'] ?? 0,
      'p_path': '$branch/$item/${newOrderRequestId()}.png',
      'p_reason': fields['reason']!.text.trim(),
    };
    final request = Map<String, dynamic>.from(imagePending as Map);
    if (request['p_item'] != item || request['p_branch'] != branch) {
      throw StateError('Image request does not match the selected item');
    }
    final path = await media.uploadImage(
      branch,
      item,
      bytes,
      request['p_path'] as String,
    );
    if (!widget.gateway.current || !mounted || generation != epoch) {
      throw StateError('Owner session changed');
    }
    if (path != request['p_path']) throw StateError('Image path mismatch');
    await widget.gateway.call('attach_owner_catalog_image', request);
    if (!widget.gateway.current || !mounted || generation != epoch) {
      throw StateError('Owner session changed');
    }
    imagePending = null;
    imageSelection = null;
  }

  Future<void> save() async {
    if (!widget.gateway.current || busy || invalid) return;
    final generation = epoch;
    var catalogueSaved = false;
    String? postSaveError;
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
      catalogueSaved = true;
      if (imageSelection != null) {
        try {
          await _persistSelectedImage(result['item_id'] as String, generation);
          notice = t(
            'تم حفظ العنصر ورفع الصورة وربطها.',
            'Item saved and image uploaded and attached.',
          );
        } catch (_) {
          postSaveError = t(
            'تم حفظ العنصر، لكن تعذر ربط الصورة. بقيت الصورة والطلب لإعادة المحاولة.',
            'The item was saved, but the image could not be attached. The image and same request are retained for retry.',
          );
          error = postSaveError;
          notice = null;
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
            postSaveError = t(
              'حُفظ المنتج، لكن تعذر تأكيد رصيد المخزون. أعد محاولة نفس حركة الجرد.',
              'Product saved, but stock was not confirmed. Retry the same stock-count request.',
            );
            error = postSaveError;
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
    if (mounted && generation == epoch && pending == null) {
      if (error == null || catalogueSaved) await load();
      if (postSaveError != null && mounted && generation == epoch) {
        setState(() => error = postSaveError);
      }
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('إضافة فئة سيارة', 'Add vehicle class')),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: code,
                decoration: InputDecoration(
                  labelText: t(
                    'رمز ثابت (مثل pickup)',
                    'Stable code (e.g. pickup)',
                  ),
                ),
              ),
              TextField(
                controller: arabic,
                decoration: InputDecoration(
                  labelText: t('الاسم بالعربية', 'Arabic name'),
                ),
              ),
              TextField(
                controller: english,
                decoration: InputDecoration(
                  labelText: t('الاسم بالإنجليزية', 'English name'),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(t('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(t('متابعة', 'Continue')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !widget.gateway.current) {
      code.dispose();
      arabic.dispose();
      english.dispose();
      return;
    }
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
        'p_reason': fields['reason']!.text.trim(),
      });
      if (mounted && generation == epoch) error = null;
    } catch (_) {
      if (mounted && generation == epoch) {
        error = t(
          'تعذر حفظ الفئة. اكتب سبب التعديل أولًا وتأكد من الرمز والأسماء.',
          'Could not save the class. Enter an audit reason and check the code and names.',
        );
      }
    } finally {
      code.dispose();
      arabic.dispose();
      english.dispose();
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
                    'رابط صورة الكتالوج HTTPS',
                    'Catalogue image HTTPS URL',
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
                      // Keep populated fields readable on narrow/mobile
                      // layouts; auto-floating labels can collide with
                      // Arabic/English values after catalogue selection.
                      floatingLabelBehavior: FloatingLabelBehavior.always,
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
                      floatingLabelBehavior: FloatingLabelBehavior.always,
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
                      floatingLabelBehavior: FloatingLabelBehavior.always,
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
                if (imageSelection != null)
                  Image.memory(
                    imageSelection!,
                    height: 160,
                    fit: BoxFit.contain,
                    errorBuilder: (_, error, stack) =>
                        const Icon(Icons.image_not_supported_outlined),
                  )
                else if (row?['image_display_url'] is String)
                  Image.network(
                    row!['image_display_url'],
                    height: 160,
                    fit: BoxFit.contain,
                    errorBuilder: (_, error, stack) =>
                        const Icon(Icons.image_not_supported_outlined),
                  ),
                if (widget.gateway is OwnerCatalogMedia) ...[
                  Text(
                    t(
                      'اختر صورة JPG/PNG حتى 8 ميجابايت واعرض معاينتها قبل الحفظ. تُرفع الصورة بعد إنشاء العنصر وربطها به بأمان؛ لا يلزم رابط خارجي.',
                      'Choose a JPG/PNG image up to 8 MB and preview it before saving. It is uploaded securely after the item is created and then attached; no external URL is required.',
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed:
                        !busy &&
                            !invalid &&
                            pending == null &&
                            widget.gateway.current &&
                            (imagePending == null || imageSelection != null)
                        ? uploadImage
                        : null,
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    label: Text(
                      imagePending != null
                          ? t(
                              'إعادة محاولة رفع الصورة نفسها',
                              'Retry the same image upload',
                            )
                          : imageSelection != null && selected != null
                          ? t('رفع الصورة وربطها', 'Upload and attach image')
                          : imageSelection != null
                          ? t('تغيير الصورة المحددة', 'Change selected image')
                          : t(
                              'اختيار صورة الخدمة أو المنتج',
                              'Choose service or product image',
                            ),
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
                  onPressed: editable ? save : null,
                  child: Text(t('حفظ الكتالوج', 'Save catalogue')),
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
