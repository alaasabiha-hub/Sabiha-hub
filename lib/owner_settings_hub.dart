import 'package:flutter/material.dart';

class OwnerSettingsItem {
  const OwnerSettingsItem({
    required this.titleAr,
    required this.titleEn,
    required this.subtitleAr,
    required this.subtitleEn,
    required this.icon,
    required this.onTap,
  });

  final String titleAr, titleEn, subtitleAr, subtitleEn;
  final IconData icon;
  final VoidCallback onTap;
}

class OwnerSettingsGroup {
  const OwnerSettingsGroup({
    required this.titleAr,
    required this.titleEn,
    required this.items,
  });

  final String titleAr, titleEn;
  final List<OwnerSettingsItem> items;
}

/// Owner-only index over existing settings modules. The cards deliberately
/// link to their authoritative screens instead of duplicating settings state.
class OwnerSettingsHubScreen extends StatelessWidget {
  const OwnerSettingsHubScreen({super.key, required this.groups});
  final List<OwnerSettingsGroup> groups;

  @override
  Widget build(BuildContext context) {
    final ar = Localizations.localeOf(context).languageCode == 'ar';
    String t(String a, String e) => ar ? a : e;
    return Scaffold(
      appBar: AppBar(title: Text(t('إعدادات المالك', 'Owner settings'))),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth >= 1120
              ? 3
              : constraints.maxWidth >= 720
              ? 2
              : 1;
          final spacing = 14.0;
          final width =
              (constraints.maxWidth - 32 - spacing * (columns - 1)) / columns;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                color: const Color(0xff071a36),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text(
                    t(
                      'إدارة الإعدادات من الوحدات المرتبطة بمصادرها الحالية. كل تغيير يحتاج صلاحية المالك وتأكيد الحفظ من النظام.',
                      'Manage settings through their current connected modules. Changes require Owner authorization and server-confirmed saves.',
                    ),
                    style: const TextStyle(color: Colors.white, height: 1.5),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              for (final group in groups) ...[
                Padding(
                  padding: const EdgeInsetsDirectional.only(
                    start: 4,
                    top: 10,
                    bottom: 8,
                  ),
                  child: Text(
                    ar ? group.titleAr : group.titleEn,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      color: const Color(0xff071a36),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: [
                    for (final item in group.items)
                      SizedBox(
                        width: width,
                        child: Card(
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: item.onTap,
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Row(
                                children: [
                                  CircleAvatar(
                                    backgroundColor: const Color(0xffeaf1fa),
                                    foregroundColor: const Color(0xff174b83),
                                    child: Icon(item.icon),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          ar ? item.titleAr : item.titleEn,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          ar
                                              ? item.subtitleAr
                                              : item.subtitleEn,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const Icon(Icons.chevron_right),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
