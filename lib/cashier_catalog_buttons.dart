import 'package:flutter/material.dart';

import 'catalog_media.dart' show CatalogImageThumbnail;

/// Uses only the authoritative catalogue supplied by the existing POS gateway.
class CashierCatalogButtons extends StatefulWidget {
  const CashierCatalogButtons({
    super.key,
    required this.items,
    required this.arabic,
    required this.enabled,
    required this.onAdd,
    this.vehicleClassName,
    this.categories = const [],
  });
  final List<Map<String, dynamic>> items;
  final List<Map<String, dynamic>> categories;
  final bool arabic, enabled;
  final String? vehicleClassName;
  final ValueChanged<Map<String, dynamic>> onAdd;
  @override
  State<CashierCatalogButtons> createState() => _CashierCatalogButtonsState();
}

class _CashierCatalogButtonsState extends State<CashierCatalogButtons> {
  String type = 'all';
  String? category;
  bool featuredOnly = false;
  String t(String ar, String en) => widget.arabic ? ar : en;

  bool canAdd(Map<String, dynamic> item) {
    if (item['item_type'] == 'service') {
      final verified =
          item['vehicle_price_verified'] == true &&
          item['vehicle_price_available'] == true &&
          item['price'] is num &&
          (item['price'] as num).isFinite;
      return verified ||
          item['vehicle_class_pick_required'] == true &&
              item['vehicle_price_available_for_some_class'] == true;
    }
    return item['price'] is num && (item['price'] as num).isFinite;
  }

  String unavailableReason(Map<String, dynamic> item) {
    if (item['item_type'] == 'service' &&
        item['vehicle_class_pick_required'] == true &&
        item['vehicle_price_available_for_some_class'] == true) {
      return t(
        'اضغط واختر فئة السيارة لإظهار السعر.',
        'Tap to choose a vehicle class and see the price.',
      );
    }
    if (item['item_type'] == 'service' &&
        item['vehicle_class_pick_required'] == true &&
        item['vehicle_price_available_for_some_class'] != true) {
      return t(
        'لا توجد أسعار Sedan أو SUV لهذه الخدمة في الفرع. أضف الأسعار من إعدادات الخدمات.',
        'No Sedan or SUV price is configured for this service at this branch. Add class prices in service settings.',
      );
    }
    if (item['item_type'] == 'service' &&
        item['vehicle_price_verified'] != true) {
      return t(
        'اختر فئة السيارة لتحديد سعر الخدمة.',
        'Choose a vehicle class to price this service.',
      );
    }
    if (item['item_type'] == 'service' &&
        item['vehicle_price_available'] != true) {
      return t(
        'لا يوجد سعر مضبوط لهذه الخدمة حسب فئة السيارة المختارة. لن يُستخدم السعر العام بدلًا منه.',
        'No price is configured for this service and vehicle class. The base catalogue price will not be used.',
      );
    }
    return t(
      'سعر هذا البند غير متاح للفرع حاليًا. حدّث القائمة أو راجع إعدادات الكتالوج.',
      'This item has no available branch price. Refresh the catalogue or review its configuration.',
    );
  }

  void explainUnavailable(Map<String, dynamic> item) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(unavailableReason(item)),
          duration: const Duration(seconds: 5),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final visible =
        widget.items
            .where(
              (item) =>
                  (type == 'all' || item['item_type'] == type) &&
                  (category == null ||
                      !widget.categories.any(
                        (c) => c['category_id'] == category,
                      ) ||
                      item['pos_category_id'] == category) &&
                  (!featuredOnly || item['pos_featured'] == true),
            )
            .toList()
          ..sort((a, b) {
            final order = ((a['pos_sort_order'] as num?) ?? 0).compareTo(
              (b['pos_sort_order'] as num?) ?? 0,
            );
            return order != 0
                ? order
                : '${a['item_id']}'.compareTo('${b['item_id']}');
          });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final tab in [
              ('all', t('الكل', 'All')),
              ('service', t('الخدمات', 'Services')),
              ('product', t('المنتجات', 'Products')),
            ])
              ChoiceChip(
                key: ValueKey('pos_type_${tab.$1}'),
                label: Text(
                  tab.$2,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                visualDensity: VisualDensity.compact,
                selected: type == tab.$1,
                onSelected: widget.enabled
                    ? (_) => setState(() => type = tab.$1)
                    : null,
              ),
          ],
        ),
        if (widget.categories.isNotEmpty)
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              ChoiceChip(
                key: const ValueKey('pos_category_all'),
                label: Text(t('كل التصنيفات', 'All categories')),
                visualDensity: VisualDensity.compact,
                selected: category == null,
                onSelected: widget.enabled
                    ? (_) => setState(() => category = null)
                    : null,
              ),
              for (final c in widget.categories)
                ChoiceChip(
                  key: ValueKey('pos_category_${c['category_id']}'),
                  label: Text('${widget.arabic ? c['name_ar'] : c['name_en']}'),
                  visualDensity: VisualDensity.compact,
                  selected: category == c['category_id'],
                  onSelected: widget.enabled
                      ? (_) => setState(
                          () => category = c['category_id'] as String,
                        )
                      : null,
                ),
            ],
          ),
        if (widget.items.any((item) => item['pos_featured'] == true))
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilterChip(
              key: const ValueKey('pos_featured'),
              label: Text(t('المفضلة', 'Favorites')),
              visualDensity: VisualDensity.compact,
              selected: featuredOnly,
              onSelected: widget.enabled
                  ? (v) => setState(() => featuredOnly = v)
                  : null,
            ),
          ),
        const SizedBox(height: 8),
        if (visible.isEmpty)
          Text(t('لا توجد بنود في هذه القائمة.', 'No items in this list.')),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = (constraints.maxWidth / 180).floor().clamp(1, 6);
            final width = (constraints.maxWidth - (columns - 1) * 9) / columns;
            final tileHeight = (width * .72).clamp(128.0, 155.0);
            return Wrap(
              spacing: 9,
              runSpacing: 9,
              children: [
                for (final item in visible)
                  Builder(
                    builder: (context) {
                      final available = canAdd(item);
                      final title =
                          '${widget.arabic ? item['name'] : item['name_en'] ?? item['name']}';
                      final reason = unavailableReason(item);
                      final unit = item['price'];
                      final fallbackIcon = item['item_type'] == 'service'
                          ? Icons.local_car_wash_outlined
                          : Icons.shopping_bag_outlined;
                      final imageUrl = item['image_display_url'] as String?;
                      return SizedBox(
                        width: width,
                        height: tileHeight,
                        child: Tooltip(
                          message: available
                              ? t('إضافة بند', 'Add line')
                              : reason,
                          child: Material(
                            color: const Color(0xff10294c),
                            elevation: 1,
                            borderRadius: BorderRadius.circular(11),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              key: ValueKey('pos_item_${item['item_id']}'),
                              onTap: widget.enabled
                                  ? available
                                        ? () => widget.onAdd(item)
                                        : () => explainUnavailable(item)
                                  : null,
                              child: Container(
                                decoration: BoxDecoration(
                                  border: Border.all(
                                    color: available
                                        ? const Color(0xff375778)
                                        : const Color(0xffd4af37),
                                  ),
                                  borderRadius: BorderRadius.circular(11),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 8,
                                ),
                                child: Semantics(
                                  button: true,
                                  label: available
                                      ? '$title, ${unit is num ? unit.toStringAsFixed(2) : t('اختر فئة السيارة', 'Choose vehicle class')}'
                                      : '$title. $reason',
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    mainAxisSize: MainAxisSize.max,
                                    children: [
                                      CatalogImageThumbnail(
                                        key: ValueKey(
                                          'cashier_catalog_image_${item['item_id']}',
                                        ),
                                        imageUrl: imageUrl,
                                        fallbackIcon: fallbackIcon,
                                        fallbackColor: available
                                            ? const Color(0xffe1e7ef)
                                            : const Color(0xfff3d66d),
                                        width: 44,
                                        height: 40,
                                        cacheWidth: 132,
                                        borderRadius: 6,
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        title,
                                        textAlign: TextAlign.center,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                          height: 1.12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        available
                                            ? unit is num
                                                  ? '${unit.toStringAsFixed(2)} EGP'
                                                  : t(
                                                      'اختر فئة السيارة',
                                                      'Choose vehicle class',
                                                    )
                                            : item['item_type'] == 'service' &&
                                                  widget.vehicleClassName !=
                                                      null
                                            ? t(
                                                'السعر غير مضبوط لـ${widget.vehicleClassName}',
                                                'No rate for ${widget.vehicleClassName}',
                                              )
                                            : t(
                                                'اختر فئة السيارة',
                                                'Choose vehicle class',
                                              ),
                                        textAlign: TextAlign.center,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: available
                                              ? const Color(0xfff3d66d)
                                              : const Color(0xffffdf75),
                                          fontSize: 11,
                                          height: 1.1,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
