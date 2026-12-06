import 'dart:async';

import 'owner_evidence_tasks.dart';
import 'owner_service_quality_patterns.dart';
import 'owner_service_operations_patterns.dart';
import 'owner_what_if.dart';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

abstract class FreeOwnerAssistantGateway {
  String? get currentUserId;
  Stream<void> get authChanges;
  Future<List<Map<String, String>>> activeBranches();
  Future<Map<String, dynamic>> ask({
    required String topic,
    required String language,
    required String from,
    required String to,
    required String branchId,
  });
}

/// Uses the existing authenticated Edge endpoint; never a model/provider client.
class SupabaseFreeOwnerAssistantGateway implements FreeOwnerAssistantGateway {
  final SupabaseClient client;
  SupabaseFreeOwnerAssistantGateway(this.client);
  @override
  String? get currentUserId => client.auth.currentUser?.id;
  @override
  Stream<void> get authChanges => client.auth.onAuthStateChange.map((_) {});
  @override
  Future<List<Map<String, String>>> activeBranches() async {
    final rows = await client
        .from('business_branches')
        .select('branch_id,name_ar,name_en,is_default')
        .eq('is_active', true)
        .order('is_default', ascending: false)
        .order('name_en');
    return rows
        .map(
          (row) => <String, String>{
            'id': row['branch_id'].toString(),
            'ar': row['name_ar'].toString(),
            'en': row['name_en'].toString(),
            'default': row['is_default'] == true ? 'true' : 'false',
          },
        )
        .toList();
  }

  @override
  Future<Map<String, dynamic>> ask({
    required String topic,
    required String language,
    required String from,
    required String to,
    required String branchId,
  }) async {
    final response = await client.functions.invoke(
      'owner-evidence-advisor',
      body: {
        'action': 'ask',
        'question': topic,
        'language': language,
        'from': from,
        'to': to,
        'branch_id': branchId,
      },
    );
    if (response.status != 200 || response.data is! Map) {
      throw const FormatException('Unavailable evidence');
    }
    return Map<String, dynamic>.from(response.data as Map);
  }
}

const _topics = <String, (String, String)>{
  'daily_report': ('التقرير اليومي الذكي', 'Daily operating report'),
  'summary': ('ملخص النشاط', 'Business summary'),
  'billing': ('إجمالي الفواتير', 'Invoice totals'),
  'collections': ('التحصيل النقدي', 'Cash collections'),
  'expenses': ('المصروفات المسجلة', 'Recorded expenses'),
  'stock': ('المخزون الحالي', 'Current stock'),
  'bookings': ('ملخص الحجوزات', 'Booking summary'),
  'reviews': ('ملخص المراجعات', 'Review summary'),
  'card_collections': ('تحصيل ماكينة البطاقة', 'Card-terminal collections'),
  'loyalty_marketing': (
    'حركة الولاء والكوبونات',
    'Loyalty and coupon activity',
  ),
  'complaints': ('الشكاوى المسجلة', 'Recorded complaints'),
  'documents': ('المستندات قريبة الانتهاء', 'Upcoming document expiries'),
  'recruitment': ('طلبات التوظيف المعلقة', 'Pending recruitment applications'),
  'service_quality': ('فحوص جودة الخدمة', 'Service quality checks'),
  'service_operations': (
    'تكرار تأخير الخدمة والشكاوى',
    'Recurring service delays and complaints',
  ),
  'inventory_purchases': ('المشتريات المستلمة', 'Received purchases'),
  'profit': ('هل الربح الفعلي متاح؟', 'Is actual profit available?'),
  'what_if': ('محاكاة قرار مالي What-if', 'Financial What-if scenario'),
  'forecast': ('هل توقع الإيرادات متاح؟', 'Is a revenue forecast available?'),
  'suspicious_activity': ('مراجعة أنماط الاسترداد', 'Refund activity review'),
  'customer_segments': (
    'شرائح العملاء حسب الزيارات المكتملة',
    'Customer segments by completed visits',
  ),
  'inventory_recommendations': (
    'مراجعة احتياج المخزون',
    'Inventory replenishment review',
  ),
  'staffing': (
    'ضغط الحجوزات وتوزيع العمالة',
    'Booking pressure and staffing coverage',
  ),
  'cash_flow': ('حركة النقد المسجلة بالوردية', 'Recorded shift cash flow'),
  'cash_commitments': (
    'الالتزامات المسجلة ومواعيد الاستحقاق',
    'Recorded expenses and due dates',
  ),
  'comprehensive_cash_flow': (
    'توقع التدفق النقدي الشامل 7 و30 و90 يومًا',
    'Comprehensive 7, 30 and 90-day cash-flow outlook',
  ),
};
final _facts = <String, (String, String, String, String, String)>{
  'billed_revenue': (
    'الفواتير',
    'Invoices',
    'business_invoices',
    'EGP',
    'window',
  ),
  'cash_net': (
    'التحصيل النقدي',
    'Cash collections',
    'business_payment_events',
    'EGP',
    'window',
  ),
  'card_terminal_net': (
    'تحصيل ماكينة البطاقة',
    'Card-terminal collections',
    'business_payment_events',
    'EGP',
    'window',
  ),
  'recorded_expenses': (
    'المصروفات المسجلة',
    'Recorded expenses',
    'business_expenses',
    'EGP',
    'window',
  ),
  'bookings': ('الحجوزات', 'Bookings', 'bookings', 'count', 'window'),
  'completed_bookings': (
    'الحجوزات المكتملة',
    'Completed bookings',
    'bookings',
    'count',
    'window',
  ),
  'distinct_booking_customers': (
    'عملاء الحجوزات',
    'Customers in bookings',
    'bookings',
    'count',
    'window',
  ),
  'active_products': (
    'المنتجات النشطة',
    'Active products',
    'business_catalog_items',
    'count',
    'current_snapshot',
  ),
  'out_of_stock_products': (
    'منتجات برصيد مسجل صفر',
    'Products with recorded zero stock',
    'business_catalog_items',
    'count',
    'current_snapshot',
  ),
  'average_review_stars': (
    'المراجعات المسجلة',
    'Recorded reviews',
    'employee_service_reviews',
    'stars',
    'window',
  ),
  'loyalty_movements': (
    'حركات الولاء المرتبطة بطلبات الفرع',
    'Order-linked loyalty movements',
    'business_loyalty_transactions',
    'count',
    'window',
  ),
  'coupon_redemptions': (
    'مرات استخدام الكوبونات المسجلة',
    'Recorded coupon redemptions',
    'business_coupon_redemptions',
    'count',
    'window',
  ),
  'active_offers': (
    'العروض النشطة حاليًا',
    'Currently active offers',
    'business_offers',
    'count',
    'current_snapshot',
  ),
  'campaign_run_count': (
    'عمليات الحملات المستهدفة للفرع',
    'Branch-targeted campaign runs',
    'get_owner_campaign_performance_for_branch',
    'count',
    'window',
  ),
  'campaign_recipient_count': (
    'مستلمو الحملات المسجلة',
    'Recorded campaign recipients',
    'get_owner_campaign_performance_for_branch',
    'count',
    'window',
  ),
  'campaign_push_accepted_count': (
    'قبول مزود Push',
    'Push provider accepted',
    'get_owner_campaign_performance_for_branch',
    'count',
    'window',
  ),
  'campaign_device_attempt_count': (
    'محاولات أجهزة Push المسجلة',
    'Recorded Push device attempts',
    'get_owner_campaign_performance_for_branch',
    'count',
    'window_device_attempts',
  ),
  'campaign_transient_failure_attempts': (
    'فشل مؤقت بمحاولات الأجهزة',
    'Transient failed device attempts',
    'get_owner_campaign_performance_for_branch',
    'count',
    'window_device_attempts',
  ),
  'campaign_uncertain_failure_attempts': (
    'محاولات أجهزة غير مؤكدة النتيجة',
    'Device attempts with uncertain outcomes',
    'get_owner_campaign_performance_for_branch',
    'count',
    'window_device_attempts',
  ),
  'campaign_unregistered_device_failures': (
    'أجهزة غير مسجلة لدى مزود Push',
    'Unregistered Push devices',
    'get_owner_campaign_performance_for_branch',
    'count',
    'window_device_attempts',
  ),
  'campaign_other_failure_attempts': (
    'أخطاء أجهزة أخرى',
    'Other device failures',
    'get_owner_campaign_performance_for_branch',
    'count',
    'window_device_attempts',
  ),
  'campaign_in_app_open_count': (
    'فتح عناصر الحملة داخل التطبيق',
    'In-app campaign opens',
    'get_owner_campaign_performance_for_branch',
    'count',
    'window',
  ),
  'campaign_in_app_open_rate_percent': (
    'معدل فتح عناصر الحملة داخل التطبيق',
    'In-app campaign open rate',
    'get_owner_campaign_performance_for_branch',
    'percent',
    'window',
  ),
  'campaign_coupon_redemption_orders': (
    'طلبات استخدمت كوبون الحملة بعد الإرسال',
    'Post-send linked-coupon orders',
    'linked_coupon_redemptions',
    'count',
    'same_branch_accepted_recipient_30_day_post_send_non_causal',
  ),
  'campaign_coupon_discount_amount': (
    'خصومات كوبونات مسجلة وليست إيرادًا محصلًا',
    'Recorded coupon discounts, not collected revenue',
    'linked_coupon_redemptions',
    'EGP',
    'recorded_coupon_discount_not_paid_revenue',
  ),
  'complaints_received': (
    'الشكاوى المسجلة خلال الفترة',
    'Complaints recorded in the period',
    'customer_complaints',
    'count',
    'window',
  ),
  'documents_expiring_30d': (
    'المستندات التي تنتهي خلال 30 يومًا',
    'Documents expiring within 30 days',
    'business_documents',
    'count',
    'current_snapshot',
  ),
  'pending_recruitment': (
    'طلبات التوظيف قيد المراجعة',
    'Recruitment applications awaiting review',
    'private.recruitment_applications',
    'count',
    'window',
  ),
  'quality_pass_rate': (
    'نسبة اجتياز فحوص الجودة المسجلة',
    'Recorded service-quality check pass rate',
    'private.service_quality_checks',
    'percent',
    'window',
  ),
  'service_delay_pattern_services': (
    'خدمات ذات عينة كافية لمقارنة التأخير الفعلي',
    'Services with enough samples to compare recorded delays',
    'get_owner_service_operations_patterns',
    'count',
    'equal_period_minimum_5',
  ),
  'service_delay_worsening_services': (
    'خدمات ارتفعت فيها نسبة البدء المتأخر',
    'Services with a higher late-start share',
    'get_owner_service_operations_patterns',
    'count',
    'equal_period_minimum_5',
  ),
  'service_complaint_pattern_services': (
    'خدمات ذات عينة كافية لمقارنة الشكاوى',
    'Services with enough samples to compare complaints',
    'get_owner_service_operations_patterns',
    'count',
    'equal_period_minimum_5',
  ),
  'service_complaint_worsening_services': (
    'خدمات ارتفع فيها معدل الشكاوى',
    'Services with a higher complaint rate',
    'get_owner_service_operations_patterns',
    'count',
    'equal_period_minimum_5',
  ),
  'received_purchase_costs': (
    'تكلفة أوامر الشراء المستلمة',
    'Recorded received purchase costs',
    'public.business_purchase_orders',
    'EGP',
    'window',
  ),
  'confirmed_net_profit': (
    'صافي الربح التشغيلي المؤكد من سجلات الفترة',
    'Confirmed net operating profit from period ledgers',
    'get_owner_finance_profit_assessment',
    'EGP',
    'window',
  ),
  'confirmed_profit_basis_revenue': (
    'الإيراد المؤكد قبل الضريبة',
    'Confirmed ex-tax revenue',
    'get_owner_finance_profit_assessment',
    'EGP',
    'window',
  ),
  'revenue_forecast_next_4w': (
    'تقدير الإيراد لأربعة أسابيع',
    'Four-week revenue estimate',
    'owner_evidence_theil_sen_weekly_series',
    'EGP',
    'projection_next_4_weeks',
  ),
  'revenue_trend_deviation_12w': (
    'الانحراف الوسيط لإيراد الأسابيع عن الاتجاه التاريخي',
    'Median historical revenue deviation from trend',
    'owner_evidence_theil_sen_weekly_series',
    'EGP',
    'historical_trend_deviation_not_interval',
  ),
  'cash_collections_projection_next_4w': (
    'تقدير التحصيل النقدي لأربعة أسابيع',
    'Four-week cash collection estimate',
    'owner_evidence_theil_sen_weekly_series',
    'EGP',
    'projection_next_4_weeks',
  ),
  'cash_trend_deviation_12w': (
    'الانحراف الوسيط للتحصيل المسجل عن الاتجاه التاريخي',
    'Median historical recorded-collection deviation from trend',
    'owner_evidence_theil_sen_weekly_series',
    'EGP',
    'historical_trend_deviation_not_interval',
  ),
  'till_cash_flow_projection_next_4w': (
    'تقدير صافي صندوق الوردية لأربعة أسابيع',
    'Four-week shift-till flow estimate',
    'owner_evidence_theil_sen_till_flow_series',
    'EGP',
    'projection_next_4_weeks',
  ),
  'till_trend_deviation_12w': (
    'الانحراف الوسيط لصافي الصندوق عن الاتجاه التاريخي',
    'Median historical net-till-flow deviation from trend',
    'owner_evidence_theil_sen_till_flow_series',
    'EGP',
    'historical_trend_deviation_not_interval',
  ),
  'confirmed_profit_run_rate_next_4w': (
    'وتيرة الربح المؤكد لأربعة أسابيع',
    'Four-week confirmed-profit run rate',
    'get_owner_finance_profit_assessment',
    'EGP',
    'projection_next_4_weeks',
  ),
  'refund_review_rate': (
    'نسبة الاستردادات',
    'Refund share',
    'get_owner_operational_assistant_analytics',
    'percent',
    'window',
  ),
  'refund_review_events': (
    'إشارات مراجعة مجمعة',
    'Aggregate review signals',
    'get_owner_operational_assistant_analytics',
    'count',
    'window',
  ),
  'refund_payment_events': (
    'حركات الاسترداد',
    'Refund events',
    'get_owner_operational_assistant_analytics',
    'count',
    'window',
  ),
  'sale_payment_events': (
    'حركات البيع',
    'Sale events',
    'get_owner_operational_assistant_analytics',
    'count',
    'window',
  ),
  'till_variance_review_shifts': (
    'ورديات بفروق نقدية للمراجعة',
    'Shifts with cash variances to review',
    'get_owner_till_variance_review_analytics',
    'count',
    'window',
  ),
  'till_variance_review_amount_abs': (
    'إجمالي فروق الصندوق المسجلة',
    'Total recorded till variance',
    'get_owner_till_variance_review_analytics',
    'EGP',
    'window',
  ),
  'transaction_review_case_count': (
    'إشارات مراجعة المعاملات المحفوظة',
    'Saved transaction review signals',
    'get_owner_financial_review_case_counts',
    'count',
    'selected_branch_period',
  ),
  'transaction_review_open_count': (
    'حالات المراجعة المفتوحة',
    'Open transaction review cases',
    'get_owner_financial_review_case_counts',
    'count',
    'selected_branch_period',
  ),
  'transaction_review_high_open_count': (
    'حالات المراجعة المفتوحة عالية الخطورة',
    'Open high-severity transaction review cases',
    'get_owner_financial_review_case_counts',
    'count',
    'selected_branch_period',
  ),
  'customer_segment_customers': (
    'عملاء عينة الشرائح',
    'Segment sample customers',
    'get_owner_operational_assistant_analytics',
    'count',
    'window',
  ),
  'customer_segment_repeat': (
    'عملاء متكررون',
    'Repeat customers',
    'get_owner_operational_assistant_analytics',
    'count',
    'window',
  ),
  'customer_segment_frequent': (
    'عملاء كثيرو الزيارة',
    'Frequent-visit customers',
    'get_owner_operational_assistant_analytics',
    'count',
    'window',
  ),
  'customer_lifecycle_sample': (
    'عملاء لديهم زيارة مكتملة حتى نهاية الفترة',
    'Customers with a completed visit by period end',
    'get_owner_operational_assistant_analytics',
    'count',
    'branch_history_as_of_window_end',
  ),
  'customer_lifecycle_active_90d': (
    'آخر زيارة مكتملة خلال 90 يومًا',
    'Last completed visit within 90 days',
    'get_owner_operational_assistant_analytics',
    'count',
    'last_completed_booking_0_to_90_days',
  ),
  'customer_lifecycle_at_risk_91_180d': (
    'آخر زيارة مكتملة منذ 91 إلى 180 يومًا',
    'Last completed visit 91 to 180 days ago',
    'get_owner_operational_assistant_analytics',
    'count',
    'last_completed_booking_91_to_180_days',
  ),
  'customer_lifecycle_lapsed_over_180d': (
    'آخر زيارة مكتملة منذ أكثر من 180 يومًا',
    'Last completed visit more than 180 days ago',
    'get_owner_operational_assistant_analytics',
    'count',
    'last_completed_booking_over_180_days',
  ),
  'inventory_review_products': (
    'منتجات لمراجعة إعادة الطلب',
    'Products to review for replenishment',
    'get_owner_operational_assistant_analytics',
    'count',
    'rolling_28_days',
  ),
  'inventory_review_units_14d': (
    'وحدات لهدف تغطية 14 يومًا',
    'Units in 14-day coverage target',
    'get_owner_operational_assistant_analytics',
    'count',
    'rolling_28_days',
  ),
  'staffing_peak_bookings_per_hour': (
    'حجوزات ساعة الذروة',
    'Peak-hour bookings',
    'get_owner_operational_assistant_analytics',
    'count',
    'window',
  ),
  'staffing_peak_hour': (
    'ساعة الذروة',
    'Peak hour',
    'get_owner_operational_assistant_analytics',
    'count',
    'window',
  ),
  'staffing_assignment_coverage': (
    'الحجوزات ذات موظف مسند',
    'Bookings with assigned staff',
    'get_owner_operational_assistant_analytics',
    'percent',
    'window',
  ),
  'expense_overdue_amount': (
    'مصروفات تجاوزت موعدها',
    'Recorded expenses past due',
    'get_owner_cash_commitment_review',
    'EGP',
    'current_horizon',
  ),
  'expense_due_30d_amount': (
    'مصروفات تستحق خلال 30 يومًا',
    'Expenses due within 30 days',
    'get_owner_cash_commitment_review',
    'EGP',
    'current_horizon',
  ),
  'expense_due_later_amount': (
    'مصروفات تستحق بعد 30 يومًا',
    'Expenses due after 30 days',
    'get_owner_cash_commitment_review',
    'EGP',
    'current_horizon',
  ),
  'expense_unknown_due_amount': (
    'مصروفات بلا موعد استحقاق',
    'Expenses with no recorded due date',
    'get_owner_cash_commitment_review',
    'EGP',
    'current_horizon',
  ),
  'payroll_unknown_due_amount': (
    'رواتب معتمدة مسجلة غير مسددة؛ موعد الدفع غير مؤكد',
    'Recorded unpaid approved payroll; payment date unconfirmed',
    'get_owner_cash_commitment_review',
    'EGP',
    'current_horizon',
  ),
  'till_recorded_cash_net': (
    'صافي النقد المسجل',
    'Recorded cash net',
    'get_owner_operational_assistant_analytics',
    'EGP',
    'window',
  ),
  'till_recorded_cash_movements_net': (
    'حركات الصندوق الصافية',
    'Net till movements',
    'get_owner_operational_assistant_analytics',
    'EGP',
    'window',
  ),
  'till_partial_net_flow': (
    'حركة النقد الجزئية',
    'Partial cash flow',
    'get_owner_operational_assistant_analytics',
    'EGP',
    'window',
  ),
  for (final horizon in <int>[7, 30, 90])
    for (final metric in <(String, String, String)>[
      ('revenue', 'الإيراد المفوتر المتوقع', 'Expected invoiced revenue'),
      ('collections', 'إجمالي التحصيل المتوقع', 'Expected total collections'),
      ('cash', 'التحصيل النقدي المتوقع', 'Expected cash collections'),
      ('fixed', 'المصروفات الثابتة المستحقة', 'Known fixed expenses due'),
      ('variable', 'المصروفات المتغيرة المتوقعة', 'Expected variable expenses'),
      ('liquidity', 'السيولة المعروفة المتوقعة', 'Projected known liquidity'),
    ])
      'cashflow_${metric.$1}_${horizon}d': (
        '${metric.$2} خلال $horizon يومًا',
        '${metric.$3} over $horizon days',
        'get_owner_comprehensive_cash_flow_forecast',
        'EGP',
        'partial_${horizon}d',
      ),
  for (final horizon in <int>[7, 30, 90])
    'cashflow_deficit_${horizon}d': (
      'مؤشر عجز محتمل خلال $horizon يومًا',
      'Possible deficit indicator over $horizon days',
      'get_owner_comprehensive_cash_flow_forecast',
      'count',
      'partial_${horizon}d_alert_indicator',
    ),
  'cashflow_opening_cash': (
    'رصيد النقدية المسجل بواسطة المالك',
    'Owner-attested cash balance',
    'get_owner_comprehensive_cash_flow_forecast',
    'EGP',
    'owner_attested_latest_24h',
  ),
  'cashflow_opening_bank': (
    'رصيد البنك المسجل بواسطة المالك',
    'Owner-attested bank balance',
    'get_owner_comprehensive_cash_flow_forecast',
    'EGP',
    'owner_attested_latest_24h',
  ),
  'cashflow_payroll_unknown_30d': (
    'رواتب معتمدة وموعد الصرف غير مسجل',
    'Approved payroll with no recorded payout date',
    'get_owner_comprehensive_cash_flow_forecast',
    'EGP',
    'payment_timing_unknown_30d',
  ),
  'cashflow_employee_commission_unknown_30d': (
    'عمولات الموظفين وتوقيت صرفها غير مسجل',
    'Employee commissions with no recorded payout timing',
    'get_owner_comprehensive_cash_flow_forecast',
    'EGP',
    'payment_timing_unknown_30d',
  ),
  'cashflow_operational_commission_unknown_30d': (
    'عمولات تشغيلية دون سجل صرف',
    'Operational commissions without a payout ledger',
    'get_owner_comprehensive_cash_flow_forecast',
    'EGP',
    'payment_timing_unknown_30d',
  ),
  'cashflow_purchase_unknown_30d': (
    'مشتريات وتوقيت دفعها غير مسجل',
    'Purchases with no recorded payment timing',
    'get_owner_comprehensive_cash_flow_forecast',
    'EGP',
    'payment_timing_unknown_30d',
  ),
  'cashflow_unpaid_expenses_unknown_30d': (
    'مصروفات غير مدفوعة بلا موعد أو خارج 30 يومًا',
    'Unpaid expenses without a date or due after 30 days',
    'get_owner_comprehensive_cash_flow_forecast',
    'EGP',
    'due_date_unknown_or_after_30d',
  ),
};
Set<String> _comprehensiveCashFlowFactIds() => {
  'cashflow_opening_cash',
  'cashflow_opening_bank',
  for (final horizon in <int>[7, 30, 90]) ...[
    for (final metric in <String>[
      'revenue',
      'collections',
      'cash',
      'fixed',
      'variable',
      'liquidity',
      'deficit',
    ])
      'cashflow_${metric}_${horizon}d',
  ],
  'cashflow_payroll_unknown_30d',
  'cashflow_employee_commission_unknown_30d',
  'cashflow_operational_commission_unknown_30d',
  'cashflow_purchase_unknown_30d',
  'cashflow_unpaid_expenses_unknown_30d',
};
const _limits = <String, (String, String)>{
  'selected_active_branch_only': (
    'الفرع النشط الذي اختاره المالك فقط.',
    'Only the active branch selected by the owner.',
  ),
  'incomplete_costs_no_actual_profit': (
    'التكاليف غير مكتملة؛ الربح الفعلي غير متاح.',
    'Costs are incomplete; actual profit is unavailable.',
  ),
  'gateway_fees_unavailable': (
    'التحصيل المسجل بالبطاقة متاح، لكن عمولات البوابة الفعلية غير متاحة.',
    'Recorded card-terminal collections are available; actual gateway fees are not.',
  ),
  'stock_is_current_not_historical': (
    'المخزون لقطة حالية وليست تاريخية.',
    'Stock is a current snapshot, not historical.',
  ),
  'workload_is_booking_count_not_employee_productivity': (
    'عدد الحجوزات لا يقيس إنتاجية الموظفين.',
    'Booking counts do not measure employee productivity.',
  ),
  'reviews_may_be_small_or_unrepresentative': (
    'قد تكون المراجعات قليلة أو غير ممثلة للجميع.',
    'Reviews may be few or unrepresentative.',
  ),
  'no_marketing_attribution': (
    'لا توجد نسبة مثبتة للنتائج إلى الحملات التسويقية.',
    'Results cannot be attributed to marketing campaigns here.',
  ),
  'no_forecast_or_causal_inference': (
    'لا توجد توقعات أو استنتاجات سببية.',
    'No forecasts or causal conclusions.',
  ),
  'forecast_limited_12_week_history': (
    'التقدير خطي لأربعة أسابيع اعتمادًا على 12 أسبوعًا مكتملًا؛ لا يلتقط الموسمية ولا يضمن النتيجة.',
    'The four-week linear estimate uses 12 complete weeks; it does not model seasonality or guarantee results.',
  ),
  'documents_are_company_wide': (
    'بيانات المستندات على مستوى الشركة وليست خاصة بفرع.',
    'Document counts are company-wide, not branch-specific.',
  ),
  'loyalty_metrics_cover_order_linked_movements': (
    'حركات الولاء تشمل السجلات المرتبطة بالطلبات فقط.',
    'Loyalty movement counts include only records linked to orders.',
  ),
  'quality_checks_are_not_employee_scores': (
    'فحوص الجودة المسجلة لا تمثل تقييم أداء كل موظف.',
    'Recorded quality checks do not score each employee.',
  ),
  'delay_uses_recorded_physical_booking_start_not_scheduled_estimate': (
    'قياس التأخير يستخدم وقت بدء فعليًا مسجلًا للحجوزات، لا تقديرًا مخططًا.',
    'Delay uses a recorded physical booking start, not a scheduled estimate.',
  ),
  'walk_in_start_delay_not_comparable_to_appointment_time': (
    'الاستقبال المباشر لا يملك موعدًا مجدولًا للمقارنة.',
    'Walk-in service has no scheduled appointment time for comparison.',
  ),
  'complaint_narrative_and_customer_identity_excluded': (
    'لم تُستخدم نصوص الشكاوى أو بيانات هوية العملاء في التحليل.',
    'Complaint narratives and customer identities are excluded.',
  ),
  'team_level_process_signal_not_individual_employee_score': (
    'هذه إشارة لتحسين عمل الفريق وليست درجة لموظف بعينه.',
    'This is a team-process signal, not an individual employee score.',
  ),
  'complaint_rate_uses_period_completions_not_causal_visit_cohort': (
    'معدل الشكاوى نسبة إلى الخدمات المكتملة في الفترة، وليس تتبعًا سببيًا لكل زيارة.',
    'Complaint rates use completions in the same period, not causal visit cohorts.',
  ),
  'small_service_groups_suppressed': (
    'تُحجب مجموعات الخدمة التي يقل عدد المشاهدات فيها عن خمس في أي فترة.',
    'Service groups with fewer than five observations in either period are suppressed.',
  ),
  'descriptive_equal_period_comparison_only': (
    'المقارنة وصفية بين فترتين متساويتين ولا تثبت سببًا أو نتيجة مستقبلية.',
    'The equal-period comparison is descriptive and establishes no cause or future outcome.',
  ),
  'purchases_are_received_records_not_recommendations': (
    'المشتريات هي أوامر مستلمة فقط وليست توصية شراء.',
    'Purchases are received orders only, not a purchase recommendation.',
  ),
  'refund_threshold_is_branch_period_review_signal_not_fraud_finding': (
    'إشارة الاسترداد مراجعة مجمعة للفرع والفترة وليست إثبات احتيال أو تحديد معاملة.',
    'Refund signal is an aggregate branch-period review, not proof of fraud or an identified transaction.',
  ),
  'customer_segments_are_completed_bookings_proxy_and_suppressed_below_20': (
    'شرائح العملاء وكيلها الحجوزات المكتملة وتُحجب دون 20 عميلًا.',
    'Customer segments use completed bookings as a proxy and are suppressed below 20 customers.',
  ),
  'customer_lifecycle_is_branch_completed_booking_recency_proxy_suppressed_below_20':
      (
        'حداثة الزيارة مبنية على الحجوزات المكتملة في الفرع وتُحجب عند صغر العينة.',
        'Visit recency is based on completed bookings at this branch and suppressed for small samples.',
      ),
  'lifecycle_counts_are_not_marketing_consent_or_campaign_eligibility': (
    'حداثة الزيارة لا تثبت الموافقة التسويقية أو أهلية الحملة.',
    'Visit recency does not establish marketing consent or campaign eligibility.',
  ),
  'suggested_units_are_review_quantities_not_purchase_orders': (
    'كميات كل صنف للمراجعة فقط؛ لم يُنشأ أمر شراء.',
    'Per-product quantities are review suggestions only; no purchase order was created.',
  ),
  'uses_recorded_pos_sale_and_service_use_movements_only': (
    'التوصيات مبنية فقط على حركات البيع واستخدام الخدمة المسجلة.',
    'Recommendations use recorded POS sales and service-use movements only.',
  ),
  'requires_five_movements_across_three_days_per_product': (
    'لا يظهر الصنف إلا بعد خمس حركات مسجلة على ثلاثة أيام.',
    'A product is listed only with at least five recorded movements across three days.',
  ),
  'current_stock_snapshot_is_compared_with_recent_usage': (
    'يُقارن الرصيد الحالي باستهلاك مسجل حديثًا؛ القائمة لقطة للمراجعة.',
    'Current stock is compared with recent usage, so the list is a review snapshot.',
  ),
  'inventory_units_are_14_day_review_targets_not_purchase_orders_or_lead_time_forecasts':
      (
        'كمية المخزون هدف مراجعة 14 يومًا، وليست أمر شراء أو توقعًا لمهلة المورد.',
        'Inventory quantity is a 14-day review target, not a purchase order or supplier lead-time forecast.',
      ),
  'staffing_metrics_are_booking_pressure_not_headcount_recommendations': (
    'مؤشرات العمالة تصف ضغط الحجوزات ولا توصي بعدد موظفين.',
    'Staffing metrics describe booking pressure and do not recommend headcount.',
  ),
  'recorded_owner_expenses_only': (
    'مراجعة الالتزامات تشمل المصروفات التي سجلها المالك فقط.',
    'Commitment review includes owner-recorded expenses only.',
  ),
  'payroll_and_commissions_without_due_dates_excluded': (
    'الرواتب والعمولات بلا موعد استحقاق لا تدخل في الإجمالي الزمني.',
    'Payroll and commissions without recorded due dates are excluded from timed totals.',
  ),
  'legacy_expenses_without_verified_due_dates_excluded': (
    'المصروفات القديمة غير الموثقة بموعد استحقاق مستبعدة.',
    'Legacy expenses without verified due dates are excluded.',
  ),
  'not_total_cash_or_bank_liquidity': (
    'هذا ليس رصيد السيولة النقدية أو البنكية بالكامل.',
    'This is not total cash or bank liquidity.',
  ),
  'recorded_amounts_require_owner_review': (
    'يجب مراجعة المبالغ المسجلة قبل اتخاذ قرار مالي.',
    'Recorded amounts require owner review before financial decisions.',
  ),
  'till_flow_excludes_bank_cash_and_non_shift_disbursements': (
    'حركة الصندوق لا تشمل النقد البنكي أو المصروفات خارج الوردية.',
    'Till flow excludes bank cash and non-shift disbursements.',
  ),
};

bool validFreeOwnerEvidence(
  Map<String, dynamic> data,
  String selected,
  String from,
  String to,
  String branchId,
) {
  if (data['mode'] != 'free_evidence_templates' ||
      data['paid_provider_allowed'] != false ||
      data['execution_supported'] != false ||
      data['requires_owner_review'] != true ||
      data['topic'] != selected ||
      !['answer', 'missing_data'].contains(data['state']) ||
      data['scope'] != 'selected_active_branch' ||
      data['branch_id'] != branchId ||
      data['period'] is! Map ||
      data['period']['from'] != from ||
      data['period']['to'] != to ||
      data['answer'] is! String ||
      (data['answer'] as String).trim().isEmpty ||
      (data['answer'] as String).length > 6000 ||
      data['facts'] is! List ||
      data['citations'] is! List ||
      (data['facts'] as List).length > 32) {
    return false;
  }
  final seen = <String>{};
  for (final raw in data['facts'] as List) {
    if (raw is! Map || raw['id'] is! String || !seen.add(raw['id'])) {
      return false;
    }
    final known = _facts[raw['id']];
    final value = raw['value'];
    if (known == null ||
        raw['source'] != known.$3 ||
        raw['unit'] != known.$4 ||
        raw['basis'] != known.$5 ||
        raw['count'] is! int ||
        (raw['count'] as int) < 0 ||
        !(value == null || value is num && value.isFinite)) {
      return false;
    }
    final matches = (data['citations'] as List).where(
      (c) =>
          c is Map &&
          c['evidence_id'] == raw['id'] &&
          c['source'] == known.$3 &&
          c['basis'] == known.$5 &&
          c['count'] == raw['count'],
    );
    if (matches.length != 1) return false;
  }
  final required = switch (selected) {
    'what_if' => {'confirmed_profit_basis_revenue', 'confirmed_net_profit'},
    'daily_report' => {
      'billed_revenue',
      'cash_net',
      'recorded_expenses',
      'confirmed_net_profit',
      'bookings',
      'completed_bookings',
      'out_of_stock_products',
      'average_review_stars',
      'complaints_received',
      'documents_expiring_30d',
    },
    'summary' =>
      _facts.entries
          .where(
            (entry) =>
                !{
                  'get_owner_operational_assistant_analytics',
                  'get_owner_till_variance_review_analytics',
                  'get_owner_cash_commitment_review',
                  'get_owner_campaign_performance_for_branch',
                  'get_owner_financial_review_case_counts',
                  'get_owner_comprehensive_cash_flow_forecast',
                  'get_owner_service_operations_patterns',
                  'linked_coupon_redemptions',
                }.contains(entry.value.$3) &&
                !{
                  'confirmed_profit_basis_revenue',
                  'revenue_forecast_next_4w',
                  'revenue_trend_deviation_12w',
                  'cash_collections_projection_next_4w',
                  'cash_trend_deviation_12w',
                  'till_cash_flow_projection_next_4w',
                  'till_trend_deviation_12w',
                  'confirmed_profit_run_rate_next_4w',
                }.contains(entry.key),
          )
          .map((entry) => entry.key)
          .toSet(),
    'billing' => {'billed_revenue'},
    'collections' => {'cash_net'},
    'expenses' => {'recorded_expenses'},
    'stock' => {'active_products', 'out_of_stock_products'},
    'bookings' => {
      'bookings',
      'completed_bookings',
      'distinct_booking_customers',
    },
    'reviews' => {'average_review_stars'},
    'card_collections' => {'card_terminal_net'},
    'loyalty_marketing' => {
      'loyalty_movements',
      'coupon_redemptions',
      'active_offers',
      'customer_segment_repeat',
      'customer_segment_frequent',
      'customer_lifecycle_sample',
      'customer_lifecycle_active_90d',
      'customer_lifecycle_at_risk_91_180d',
      'customer_lifecycle_lapsed_over_180d',
      'campaign_run_count',
      'campaign_recipient_count',
      'campaign_push_accepted_count',
      'campaign_device_attempt_count',
      'campaign_transient_failure_attempts',
      'campaign_uncertain_failure_attempts',
      'campaign_unregistered_device_failures',
      'campaign_other_failure_attempts',
      'campaign_in_app_open_count',
      'campaign_in_app_open_rate_percent',
      'campaign_coupon_redemption_orders',
      'campaign_coupon_discount_amount',
    },
    'complaints' => {'complaints_received'},
    'documents' => {'documents_expiring_30d'},
    'recruitment' => {'pending_recruitment'},
    'service_quality' => {'quality_pass_rate'},
    'service_operations' => {
      'service_delay_pattern_services',
      'service_delay_worsening_services',
      'service_complaint_pattern_services',
      'service_complaint_worsening_services',
    },
    'inventory_purchases' => {'received_purchase_costs'},
    'profit' => {'confirmed_net_profit'},
    'forecast' => {
      'revenue_forecast_next_4w',
      'revenue_trend_deviation_12w',
      'cash_collections_projection_next_4w',
      'cash_trend_deviation_12w',
      'till_cash_flow_projection_next_4w',
      'till_trend_deviation_12w',
      'confirmed_profit_run_rate_next_4w',
    },
    'suspicious_activity' => {
      'refund_review_rate',
      'refund_review_events',
      'refund_payment_events',
      'sale_payment_events',
      'till_variance_review_shifts',
      'till_variance_review_amount_abs',
      'transaction_review_case_count',
      'transaction_review_open_count',
      'transaction_review_high_open_count',
    },
    'customer_segments' => {
      'customer_segment_customers',
      'customer_segment_repeat',
      'customer_segment_frequent',
      'customer_lifecycle_sample',
      'customer_lifecycle_active_90d',
      'customer_lifecycle_at_risk_91_180d',
      'customer_lifecycle_lapsed_over_180d',
    },
    'inventory_recommendations' => {
      'inventory_review_products',
      'inventory_review_units_14d',
    },
    'staffing' => {
      'staffing_peak_bookings_per_hour',
      'staffing_peak_hour',
      'staffing_assignment_coverage',
    },
    'cash_flow' => {
      'till_recorded_cash_net',
      'till_recorded_cash_movements_net',
      'till_partial_net_flow',
    },
    'cash_commitments' => {
      'expense_overdue_amount',
      'expense_due_30d_amount',
      'expense_due_later_amount',
      'expense_unknown_due_amount',
      'payroll_unknown_due_amount',
    },
    'comprehensive_cash_flow' => _comprehensiveCashFlowFactIds(),
    _ => <String>{},
  };
  return seen.length == required.length &&
      seen.containsAll(required) &&
      (data['citations'] as List).length == seen.length &&
      (required.isNotEmpty || data['state'] == 'missing_data');
}

/// Read-only bounded questions; no prompt editor, execution, persistence or paid AI.
class FreeOwnerAssistantPanel extends StatefulWidget {
  final SupabaseClient? client;
  final FreeOwnerAssistantGateway? gateway;
  final String? selectedBranchId;
  final DateTime from;
  final DateTime to;
  const FreeOwnerAssistantPanel({
    super.key,
    this.client,
    this.gateway,
    this.selectedBranchId,
    required this.from,
    required this.to,
  }) : assert(client != null || gateway != null);
  @override
  State<FreeOwnerAssistantPanel> createState() =>
      _FreeOwnerAssistantPanelState();
}

class _FreeOwnerAssistantPanelState extends State<FreeOwnerAssistantPanel> {
  late FreeOwnerAssistantGateway gateway;
  StreamSubscription<void>? subscription;
  String topic = 'summary';
  String? locale;
  Map<String, dynamic>? answer;
  String? error;
  bool busy = false;
  List<Map<String, String>> branches = const [];
  String? branchId;
  int generation = 0;
  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;
  String day(DateTime d) => d.toIso8601String().substring(0, 10);

  void invalidate() {
    generation++;
    answer = null;
    error = null;
    busy = false;
  }

  void bind() {
    gateway =
        widget.gateway ?? SupabaseFreeOwnerAssistantGateway(widget.client!);
    subscription = gateway.authChanges.listen((_) {
      if (mounted) setState(invalidate);
    });
    gateway
        .activeBranches()
        .then((items) {
          if (!mounted) return;
          setState(() {
            branches = items;
            final requested = widget.selectedBranchId;
            branchId =
                requested != null &&
                    items.any((item) => item['id'] == requested)
                ? requested
                : branchId ??
                      items
                          .where((item) => item['default'] == 'true')
                          .firstOrNull?['id'] ??
                      items.firstOrNull?['id'];
            invalidate();
          });
        })
        .catchError((_) {});
  }

  @override
  void initState() {
    super.initState();
    bind();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = Localizations.localeOf(context).languageCode;
    if (locale != next) invalidate();
    locale = next;
  }

  @override
  void didUpdateWidget(covariant FreeOwnerAssistantPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.gateway != widget.gateway ||
        oldWidget.client != widget.client) {
      subscription?.cancel();
      invalidate();
      bind();
    } else {
      final branchChanged =
          oldWidget.selectedBranchId != widget.selectedBranchId;
      if (branchChanged) branchId = widget.selectedBranchId;
      if (branchChanged ||
          day(oldWidget.from) != day(widget.from) ||
          day(oldWidget.to) != day(widget.to)) {
        invalidate();
      }
    }
  }

  @override
  void dispose() {
    generation++;
    subscription?.cancel();
    super.dispose();
  }

  bool valid(
    Map<String, dynamic> data,
    String selected,
    String from,
    String to,
    String branchId,
  ) => validFreeOwnerEvidence(data, selected, from, to, branchId);

  Future<void> ask() async {
    final actor = gateway.currentUserId;
    if (busy || actor == null) return;
    final token = ++generation;
    final selectedFrom = day(widget.from),
        selectedTo = day(widget.to),
        selected = topic,
        selectedBranch = branchId;
    if (selectedBranch == null) return;
    final from = selected == 'daily_report' ? selectedTo : selectedFrom,
        to = selectedTo;
    final language = ar ? 'ar' : 'en';
    setState(() {
      busy = true;
      answer = null;
      error = null;
    });
    bool current() =>
        mounted &&
        token == generation &&
        gateway.currentUserId == actor &&
        day(widget.from) == selectedFrom &&
        day(widget.to) == selectedTo &&
        branchId == selectedBranch &&
        (ar ? 'ar' : 'en') == language;
    try {
      final data = await gateway.ask(
        topic: selected,
        language: language,
        from: from,
        to: to,
        branchId: selectedBranch,
      );
      if (!current()) return;
      if (!valid(data, selected, from, to, selectedBranch)) {
        throw const FormatException('Unsupported evidence');
      }
      setState(() => answer = data);
    } catch (e) {
      if (!current()) return;
      setState(
        () => error =
            e is FunctionException && (e.status == 401 || e.status == 403)
            ? 'denied'
            : 'unavailable',
      );
    } finally {
      if (current()) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = gateway.currentUserId != null;
    final local = MaterialLocalizations.of(context);
    return Card(
      key: const ValueKey('free-owner-assistant'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              t('مساعد المالك المجاني', 'Free owner assistant'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            TextButton.icon(
              key: const ValueKey('free-owner-chat-open'),
              onPressed: !signedIn || busy || branchId == null
                  ? null
                  : () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => FreeOwnerChatScreen(
                          gateway: gateway,
                          from: widget.from,
                          to: widget.to,
                          branchId: branchId!,
                        ),
                      ),
                    ),
              icon: const Icon(Icons.chat_bubble_outline),
              label: Text(
                t('محادثة الأسئلة المدعومة', 'Supported-question chat'),
              ),
            ),
            if (widget.client != null)
              TextButton.icon(
                onPressed: !signedIn || busy
                    ? null
                    : () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => OwnerEvidenceTasksScreen(
                            gateway: SupabaseOwnerEvidenceTasksGateway(
                              widget.client!,
                            ),
                            from: widget.from,
                            to: widget.to,
                          ),
                        ),
                      ),
                icon: const Icon(Icons.fact_check_outlined),
                label: Text(
                  t('المقترحات وسجل الموافقات', 'Proposals and approvals'),
                ),
              ),
            const SizedBox(height: 8),
            Text(
              t(
                'إجابات محددة من السجلات فقط؛ لا نماذج مدفوعة ولا تنفيذ تغييرات.',
                'Bounded answers from recorded evidence only; no paid models or business changes.',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '${t('من', 'From')}: ${local.formatMediumDate(widget.from)}\n${t('إلى', 'To')}: ${local.formatMediumDate(widget.to)}',
            ),
            if (topic == 'daily_report')
              Text(
                t(
                  'سيُستخدم تاريخ «إلى» كتاريخ التقرير اليومي.',
                  'The “To” date will be used for the daily report.',
                ),
              ),
            if (branches.isNotEmpty && widget.selectedBranchId == null)
              DropdownButtonFormField<String>(
                key: const ValueKey('free-owner-branch'),
                initialValue: branchId,
                decoration: InputDecoration(labelText: t('الفرع', 'Branch')),
                items: branches
                    .map(
                      (item) => DropdownMenuItem<String>(
                        value: item['id'],
                        child: Text(ar ? item['ar']! : item['en']!),
                      ),
                    )
                    .toList(),
                onChanged: busy
                    ? null
                    : (value) => setState(() {
                        invalidate();
                        branchId = value;
                      }),
              ),
            if (widget.client != null && signedIn && branchId != null) ...[
              if (topic == 'service_quality') ...[
                OwnerServiceQualityPatternsReview(
                  key: ValueKey(
                    'owner-service-quality-patterns-$branchId-${gateway.currentUserId}',
                  ),
                  gateway: SupabaseOwnerServiceQualityPatternsGateway(
                    widget.client!,
                  ),
                  branchId: branchId!,
                  from: widget.from,
                  to: widget.to,
                  arabic: ar,
                  enabled: !busy,
                ),
                const SizedBox(height: 12),
              ],
              if (topic == 'service_operations') ...[
                OwnerServiceOperationsPatternsReview(
                  key: ValueKey(
                    'owner-service-operations-$branchId-${gateway.currentUserId}',
                  ),
                  gateway: SupabaseOwnerServiceOperationsPatternsGateway(
                    widget.client!,
                  ),
                  branchId: branchId!,
                  from: widget.from,
                  to: widget.to,
                  arabic: ar,
                  enabled: !busy,
                ),
                const SizedBox(height: 12),
              ],
              const SizedBox(height: 12),
              OwnerInventoryReplenishmentReview(
                key: ValueKey(
                  'owner-inventory-replenishment-$branchId-${gateway.currentUserId}',
                ),
                client: widget.client!,
                branchId: branchId!,
                identityKey: gateway.currentUserId!,
                enabled: !busy,
              ),
              const SizedBox(height: 12),
              OwnerStaffingDemandReview(
                key: ValueKey(
                  'owner-staffing-demand-$branchId-${gateway.currentUserId}',
                ),
                client: widget.client!,
                branchId: branchId!,
                identityKey: gateway.currentUserId!,
                from: widget.from,
                to: widget.to,
                enabled: !busy,
              ),
            ],
            const SizedBox(height: 12),
            InputDecorator(
              decoration: InputDecoration(
                labelText: t('السؤال', 'Question'),
                border: const OutlineInputBorder(),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  key: const ValueKey('free-owner-topic'),
                  value: topic,
                  isExpanded: true,
                  onChanged: busy
                      ? null
                      : (value) {
                          if (value != null) {
                            setState(() {
                              invalidate();
                              topic = value;
                            });
                          }
                        },
                  items: _topics.entries
                      .map(
                        (e) => DropdownMenuItem(
                          value: e.key,
                          child: Text(
                            ar ? e.value.$1 : e.value.$2,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const ValueKey('free-owner-ask'),
              onPressed: !signedIn || busy ? null : ask,
              icon: const Icon(Icons.manage_search),
              label: Text(
                busy
                    ? t('جارٍ مراجعة الأدلة…', 'Checking evidence…')
                    : t('عرض الإجابة', 'Show answer'),
              ),
            ),
            if (!signedIn)
              Text(
                t(
                  'سجّل الدخول بحساب المالك لعرض الأدلة.',
                  'Sign in as owner to view evidence.',
                ),
              ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  error == 'denied'
                      ? t(
                          'انتهت الجلسة أو لا يوجد إذن المالك. لم تُعرض بيانات جديدة.',
                          'Session expired or owner access denied. No new evidence was displayed.',
                        )
                      : t(
                          'لا تتوفر إجابة موثوقة لهذا الطلب حاليًا. لم تتغير أي سجلات.',
                          'A supported evidence answer is unavailable right now. No records were changed.',
                        ),
                ),
              ),
            if (answer != null) ...[
              const Divider(height: 24),
              if (answer!['state'] == 'missing_data')
                Text(
                  t(
                    'بيانات غير متاحة أو غير مكتملة',
                    'Unavailable or incomplete data',
                  ),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              Text(
                answer!['answer'] as String,
                key: const ValueKey('free-owner-answer'),
              ),
              if (topic == 'what_if')
                OwnerWhatIfPanel(
                  key: const ValueKey('free-owner-what-if'),
                  facts: (answer!['facts'] as List)
                      .whereType<Map>()
                      .map((fact) => Map<String, dynamic>.from(fact))
                      .toList(),
                  arabic: ar,
                ),
              const SizedBox(height: 12),
              Text(
                t('مصادر الأدلة', 'Evidence sources'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if ((answer!['facts'] as List).isEmpty)
                Text(
                  t(
                    'لا توجد أرقام مستندة إلى أدلة لحساب هذه النتيجة.',
                    'No evidence-backed figures are available to calculate this result.',
                  ),
                ),
              for (final raw in answer!['facts'] as List)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '${ar ? _facts[raw['id']]!.$1 : _facts[raw['id']]!.$2} · ${raw['basis'] == 'current_snapshot'
                        ? t('لقطة حالية', 'Current snapshot')
                        : raw['basis'] == 'projection_next_4_weeks'
                        ? t('تقدير 4 أسابيع', '4-week estimate')
                        : raw['basis'] == 'rolling_28_days'
                        ? t('استهلاك 28 يومًا', '28-day usage')
                        : raw['basis'] == 'historical_trend_deviation_not_interval'
                        ? t('تذبذب تاريخي، ليس نطاق ثقة', 'Historical variability, not a confidence interval')
                        : t('الفترة المختارة', 'Selected period')} · ${t('السجلات المطابقة', 'Matching records')}: ${raw['count']}',
                  ),
                ),
              const SizedBox(height: 12),
              Text(
                t('نطاق الإجابة وحدودها', 'Scope and limitations'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              for (final code
                  in (answer!['limitations'] is List
                      ? answer!['limitations'] as List
                      : const []))
                if (_limits.containsKey(code))
                  Text(ar ? _limits[code]!.$1 : _limits[code]!.$2),
              Text(
                t(
                  'مراجعة المالك مطلوبة؛ لا ينفّذ المساعد أي إجراء.',
                  'Owner review is required; this assistant executes no actions.',
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Owner-only, branch-scoped purchase quantities. This review never creates a
/// purchase order or changes stock; the guarded RPC remains authoritative.
class OwnerInventoryReplenishmentReview extends StatefulWidget {
  final SupabaseClient? client;
  final String branchId;
  final String identityKey;
  final bool enabled;
  final Future<Map<String, dynamic>> Function(String branch)? loader;
  const OwnerInventoryReplenishmentReview({
    super.key,
    this.client,
    required this.branchId,
    this.identityKey = '',
    this.enabled = true,
    this.loader,
  });

  @override
  State<OwnerInventoryReplenishmentReview> createState() =>
      _OwnerInventoryReplenishmentReviewState();
}

class _OwnerInventoryReplenishmentReviewState
    extends State<OwnerInventoryReplenishmentReview> {
  Map<String, dynamic>? result;
  bool loading = false;
  String? error;
  int generation = 0;
  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;

  @override
  void didUpdateWidget(covariant OwnerInventoryReplenishmentReview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.branchId != widget.branchId ||
        oldWidget.client != widget.client ||
        oldWidget.identityKey != widget.identityKey ||
        oldWidget.loader != widget.loader) {
      generation++;
      result = null;
      error = null;
      loading = false;
    }
  }

  @override
  void dispose() {
    generation++;
    super.dispose();
  }

  Future<void> load() async {
    if (!widget.enabled || loading || widget.branchId.trim().isEmpty) return;
    final request = ++generation;
    final branch = widget.branchId;
    final identity = widget.identityKey;
    setState(() {
      loading = true;
      error = null;
      result = null;
    });
    try {
      final raw = widget.loader != null
          ? await widget.loader!(branch)
          : await _loadRecommendations(branch);
      if (!mounted ||
          request != generation ||
          branch != widget.branchId ||
          identity != widget.identityKey) {
        return;
      }
      if (raw['branch_id'] != branch ||
          raw['scope'] != 'selected_active_branch' ||
          raw['as_of'] is! String ||
          raw['recommendations'] is! List ||
          (raw['recommendations'] as List).length > 100 ||
          raw['limitations'] is! List ||
          (raw['limitations'] as List).length > 20 ||
          raw['eligible_products'] is! int ||
          raw['eligible_products'] < 0) {
        throw const FormatException('Invalid replenishment response');
      }
      final recommendations = <Map<String, dynamic>>[];
      for (final row in raw['recommendations'] as List) {
        if (row is! Map ||
            row['item_id'] is! String ||
            row['name_ar'] is! String ||
            row['name_en'] is! String) {
          throw const FormatException('Invalid product recommendation');
        }
        for (final field in [
          'current_stock',
          'incoming_units',
          'consumed_units_28d',
          'supplier_lead_time_days',
          'minimum_order_quantity',
          'target_stock',
          'units_to_review',
        ]) {
          final value = row[field];
          if (value is! num ||
              !value.isFinite ||
              value < 0 ||
              value != value.roundToDouble()) {
            throw const FormatException('Invalid recommendation quantity');
          }
        }
        recommendations.add(Map<String, dynamic>.from(row));
      }
      setState(
        () => result = {
          ...Map<String, dynamic>.from(raw),
          'recommendations': recommendations,
        },
      );
    } catch (e) {
      if (mounted && request == generation) {
        setState(
          () => error =
              e is FunctionException && (e.status == 401 || e.status == 403)
              ? 'denied'
              : 'unavailable',
        );
      }
    } finally {
      if (mounted && request == generation) setState(() => loading = false);
    }
  }

  Future<Map<String, dynamic>> _loadRecommendations(String branch) async {
    final client = widget.client;
    if (client == null) {
      throw const FormatException('Inventory recommendation gateway missing');
    }
    final raw = await client.rpc(
      'get_owner_inventory_replenishment_recommendations',
      params: {'p_branch': branch},
    );
    if (raw is! Map) {
      throw const FormatException('Invalid recommendation response');
    }
    return Map<String, dynamic>.from(raw);
  }

  @override
  Widget build(BuildContext context) => Card(
    key: const ValueKey('owner-inventory-replenishment'),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t('مراجعة كميات إعادة الشراء', 'Purchase quantity review'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(
            t(
              'توصيات هذا الفرع تطرح الوارد المؤكد وتراعي مهلة المورد والحد الأدنى للطلب. لا تنشئ أمر شراء.',
              'This branch review deducts confirmed incoming units and considers supplier lead time and minimum order. It does not create a purchase order.',
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: const ValueKey('owner-inventory-replenishment-load'),
              onPressed: !widget.enabled || loading ? null : load,
              icon: loading
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.inventory_2_outlined),
              label: Text(
                loading
                    ? t('جارٍ التحميل…', 'Loading…')
                    : t('عرض الأصناف والكميات', 'Show products and quantities'),
              ),
            ),
          ),
          if (error != null)
            Text(
              error == 'denied'
                  ? t(
                      'هذه البيانات متاحة للمالك المخول فقط.',
                      'This data is available to an authorized owner only.',
                    )
                  : t(
                      'تعذر تحميل التوصيات. تحقق من الفرع والاتصال ثم أعد المحاولة.',
                      'Recommendations could not be loaded. Check branch access and connection, then retry.',
                    ),
              key: const ValueKey('owner-inventory-replenishment-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (result != null) ...[
            Text(
              '${t('الفرع', 'Branch')}: ${result!['branch_id']} · ${t('حتى', 'As of')}: ${result!['as_of']}',
            ),
            if ((result!['recommendations'] as List).isEmpty)
              Text(
                t(
                  'لا توجد كميات لإعادة الطلب وفق البيانات المتاحة.',
                  'No reorder quantities are indicated by the available data.',
                ),
              ),
            for (final row
                in (result!['recommendations'] as List)
                    .cast<Map<String, dynamic>>())
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  ar ? row['name_ar'] as String : row['name_en'] as String,
                ),
                subtitle: Text(
                  '${t('المخزون', 'On hand')}: ${row['current_stock']} · ${t('وارد غير مستلم', 'Unreceived incoming')}: ${row['incoming_units']}\n'
                  '${t('الاستهلاك 28 يومًا', '28-day usage')}: ${row['consumed_units_28d']} · ${t('مهلة المورد', 'Lead time')}: ${row['supplier_lead_time_days']} ${t('يوم', 'days')} · ${t('الحد الأدنى', 'Minimum order')}: ${row['minimum_order_quantity']}',
                ),
                trailing: Text(
                  '${row['units_to_review']}\n${t('للمراجعة', 'review')}',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            for (final code in (result!['limitations'] as List? ?? const []))
              if (_limits[code] != null)
                Text(ar ? _limits[code]!.$1 : _limits[code]!.$2),
          ],
        ],
      ),
    ),
  );
}

/// Owner-only, branch-scoped comparison of configured booking demand against
/// scheduled shifts (future) or recorded attendance (current/past). It does not
/// estimate unrecorded attendance or make staffing decisions.
class OwnerStaffingDemandReview extends StatefulWidget {
  final SupabaseClient? client;
  final String branchId;
  final String identityKey;
  final DateTime from, to;
  final bool enabled;
  final Future<Map<String, dynamic>> Function(
    String branch,
    String from,
    String to,
  )?
  loader;
  const OwnerStaffingDemandReview({
    super.key,
    this.client,
    required this.branchId,
    required this.from,
    required this.to,
    this.identityKey = '',
    this.enabled = true,
    this.loader,
  });

  @override
  State<OwnerStaffingDemandReview> createState() =>
      _OwnerStaffingDemandReviewState();
}

class _OwnerStaffingDemandReviewState extends State<OwnerStaffingDemandReview> {
  Map<String, dynamic>? result;
  bool loading = false;
  String? error;
  int generation = 0;
  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;

  static String _day(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  @override
  void didUpdateWidget(covariant OwnerStaffingDemandReview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.branchId != widget.branchId ||
        oldWidget.client != widget.client ||
        oldWidget.identityKey != widget.identityKey ||
        oldWidget.from != widget.from ||
        oldWidget.to != widget.to ||
        oldWidget.loader != widget.loader) {
      generation++;
      result = null;
      error = null;
      loading = false;
    }
  }

  @override
  void dispose() {
    generation++;
    super.dispose();
  }

  Future<void> load() async {
    if (!widget.enabled || loading || widget.branchId.trim().isEmpty) return;
    final start = DateTime(
      widget.from.year,
      widget.from.month,
      widget.from.day,
    );
    final end = DateTime(widget.to.year, widget.to.month, widget.to.day);
    final span = end.difference(start).inDays;
    if (span < 0 || span > 31) {
      setState(() {
        result = null;
        error = 'period';
      });
      return;
    }
    final request = ++generation;
    final branch = widget.branchId;
    final identity = widget.identityKey;
    final from = _day(start), to = _day(end);
    setState(() {
      loading = true;
      error = null;
      result = null;
    });
    try {
      final raw = widget.loader != null
          ? await widget.loader!(branch, from, to)
          : await _loadDemand(branch, from, to);
      if (!mounted ||
          request != generation ||
          branch != widget.branchId ||
          identity != widget.identityKey ||
          from != _day(widget.from) ||
          to != _day(widget.to)) {
        return;
      }
      if (raw['branch_id'] != branch ||
          raw['scope'] != 'selected_active_branch' ||
          raw['from'] != from ||
          raw['to'] != to ||
          raw['timezone'] is! String ||
          (raw['timezone'] as String).isEmpty ||
          raw['booking_count'] is! num ||
          raw['review_windows'] is! List ||
          (raw['review_windows'] as List).length > 24 ||
          raw['limitations'] is! List ||
          (raw['limitations'] as List).length > 20) {
        throw const FormatException('Invalid staffing response');
      }
      for (final field in [
        'booking_count',
        'peak_required_workers',
        'peak_assigned_workers',
        'peak_available_workers',
        'peak_scheduled_workers',
        'peak_attendance_workers',
        'shortage_windows',
        'surplus_windows',
      ]) {
        final value = raw[field];
        if (value is! num ||
            !value.isFinite ||
            value < 0 ||
            value != value.roundToDouble() ||
            value > 10000000) {
          throw const FormatException('Invalid staffing total');
        }
      }
      final windows = <Map<String, dynamic>>[];
      for (final item in raw['review_windows'] as List) {
        if (item is! Map ||
            item['at'] is! String ||
            DateTime.tryParse(item['at'] as String) == null ||
            !const {
              'scheduled_roster',
              'clocked_attendance',
            }.contains(item['coverage_basis'])) {
          throw const FormatException('Invalid staffing window');
        }
        for (final field in [
          'required_workers',
          'assigned_workers',
          'scheduled_workers',
          'attendance_workers',
          'available_workers',
          'gap',
        ]) {
          final value = item[field];
          if (value is! num ||
              !value.isFinite ||
              value != value.roundToDouble() ||
              value.abs() > 10000000 ||
              (field != 'gap' && value < 0)) {
            throw const FormatException('Invalid staffing window count');
          }
        }
        windows.add(Map<String, dynamic>.from(item));
      }
      setState(
        () => result = {
          ...Map<String, dynamic>.from(raw),
          'review_windows': windows,
        },
      );
    } catch (e) {
      if (mounted && request == generation) {
        setState(
          () => error =
              e is FunctionException && (e.status == 401 || e.status == 403)
              ? 'denied'
              : 'unavailable',
        );
      }
    } finally {
      if (mounted && request == generation) setState(() => loading = false);
    }
  }

  Future<Map<String, dynamic>> _loadDemand(
    String branch,
    String from,
    String to,
  ) async {
    final client = widget.client;
    if (client == null) throw const FormatException('Staffing gateway missing');
    final raw = await client.rpc(
      'get_owner_staffing_demand_recommendations',
      params: {'p_branch': branch, 'p_from': from, 'p_to': to},
    );
    if (raw is! Map) throw const FormatException('Invalid staffing response');
    return Map<String, dynamic>.from(raw);
  }

  @override
  Widget build(BuildContext context) => Card(
    key: const ValueKey('owner-staffing-demand'),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t('مقارنة ضغط الحجوزات بالعمالة', 'Booking demand and staffing'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(
            t(
              'المطلوب من إعداد كل خدمة؛ المتاح مستقبلًا من الورديات المجدولة، والحالي/الماضي من الحضور المسجل. القياس عند بدايات الحجوزات فقط؛ الإشارة الموجبة عجز والسالبة زيادة، والزيادة ليست توصية بخفض العمالة.',
              'Required staffing comes from each service setting. Future availability uses scheduled shifts; current/past availability uses recorded attendance. Samples are at booking starts only; positive gap means shortage, negative means surplus, and surplus is not a recommendation to reduce staff.',
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: const ValueKey('owner-staffing-demand-load'),
              onPressed: !widget.enabled || loading ? null : load,
              icon: loading
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.groups_outlined),
              label: Text(
                loading
                    ? t('جارٍ التحميل…', 'Loading…')
                    : t('عرض ضغط العمالة', 'Review staffing coverage'),
              ),
            ),
          ),
          if (error != null)
            Text(
              switch (error) {
                'denied' => t(
                  'هذه البيانات متاحة للمالك المخول فقط.',
                  'This data is available to an authorized owner only.',
                ),
                'period' => t(
                  'اختر فترة من يوم واحد إلى 32 يومًا.',
                  'Choose a period from one to 32 days.',
                ),
                _ => t(
                  'تعذر تحميل التغطية. تحقق من الفرع والاتصال ثم أعد المحاولة.',
                  'Coverage could not be loaded. Check branch access and connection, then retry.',
                ),
              },
              key: const ValueKey('owner-staffing-demand-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (result != null) ...[
            Text(
              '${t('المنطقة الزمنية', 'Time zone')}: ${result!['timezone']} · '
              '${t('الحجوزات', 'Bookings')}: ${result!['booking_count']} · '
              '${t('أقصى المطلوب', 'Peak required')}: ${result!['peak_required_workers']} · '
              '${t('المتاح', 'Available')}: ${result!['peak_available_workers']} · '
              '${t('نوافذ نقص', 'Shortage windows')}: ${result!['shortage_windows']} · '
              '${t('نوافذ زيادة', 'Surplus windows')}: ${result!['surplus_windows']}',
            ),
            for (final row
                in (result!['review_windows'] as List)
                    .cast<Map<String, dynamic>>())
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${(row['at'] as String).replaceFirst('T', ' ')} ${result!['timezone']}',
                ),
                subtitle: Text(
                  '${t('المطلوب', 'Required')}: ${row['required_workers']} · '
                  '${t('المسند', 'Assigned')}: ${row['assigned_workers']} · '
                  '${t('المتاح', 'Available')}: ${row['available_workers']} · '
                  '${t('الأساس', 'Basis')}: ${row['coverage_basis']}',
                ),
                trailing: Text(
                  '${(row['gap'] as num) > 0 ? '+' : ''}${row['gap']}',
                  style: TextStyle(
                    color: (row['gap'] as num) > 0
                        ? Theme.of(context).colorScheme.error
                        : Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
          ],
        ],
      ),
    ),
  );
}

/// Bounded chat using the existing free server engine, never an external model.
class FreeOwnerChatScreen extends StatefulWidget {
  final FreeOwnerAssistantGateway gateway;
  final DateTime from, to;
  final String branchId;
  const FreeOwnerChatScreen({
    super.key,
    required this.gateway,
    required this.from,
    required this.to,
    required this.branchId,
  });
  @override
  State<FreeOwnerChatScreen> createState() => _FreeOwnerChatScreenState();
}

class _FreeOwnerChatScreenState extends State<FreeOwnerChatScreen> {
  final question = TextEditingController();
  final history = <Map<String, dynamic>>[];
  StreamSubscription<dynamic>? subscription;
  int epoch = 0;
  bool busy = false, invalid = false;
  String? error, language;
  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String t(String a, String e) => ar ? a : e;
  String day(DateTime date) => date.toIso8601String().substring(0, 10);
  void clear() {
    epoch++;
    history.clear();
    question.clear();
    error = null;
    busy = false;
  }

  void bind() {
    final gateway = widget.gateway;
    void invalidate() {
      if (mounted) {
        setState(() {
          invalid = true;
          clear();
        });
      }
    }

    if (gateway is SupabaseFreeOwnerAssistantGateway) {
      final session = gateway.client.auth.currentSession;
      subscription = gateway.client.auth.onAuthStateChange.listen((event) {
        final replay =
            event.session?.accessToken == session?.accessToken &&
            event.session?.user.id == session?.user.id &&
            const {
              AuthChangeEvent.initialSession,
              AuthChangeEvent.signedIn,
              AuthChangeEvent.tokenRefreshed,
            }.contains(event.event);
        if (!replay) invalidate();
      });
    } else {
      subscription = gateway.authChanges.listen((_) => invalidate());
    }
  }

  @override
  void initState() {
    super.initState();
    bind();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = ar ? 'ar' : 'en';
    if (language != next) clear();
    language = next;
  }

  @override
  void didUpdateWidget(covariant FreeOwnerChatScreen old) {
    super.didUpdateWidget(old);
    if (old.gateway != widget.gateway) {
      subscription?.cancel();
      clear();
      invalid = false;
      bind();
    } else if (day(old.from) != day(widget.from) ||
        day(old.to) != day(widget.to)) {
      clear();
    }
  }

  @override
  void dispose() {
    epoch++;
    subscription?.cancel();
    question.dispose();
    super.dispose();
  }

  String normalize(String value) => value
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[؟?!.،,]+$'), '')
      .replaceAll(RegExp(r'\s+'), ' ');
  static const _questionAliases = <String, String>{
    'total sales': 'billing',
    'how much did we sell': 'billing',
    'كم المبيعات': 'billing',
    'إجمالي المبيعات': 'billing',
    'how much cash did we collect': 'collections',
    'how much did we collect': 'collections',
    'what have we collected': 'collections',
    'كم حصلنا نقدًا': 'collections',
    'ما صافي التحصيل': 'collections',
    'how much did the card terminal collect': 'card_collections',
    'كم جمعنا على ماكينة البطاقة': 'card_collections',
    'how many loyalty movements and coupon redemptions': 'loyalty_marketing',
    'ما حركة الولاء واستخدام الكوبونات': 'loyalty_marketing',
    'how many complaints were received': 'complaints',
    'كم شكوى وردت خلال الفترة': 'complaints',
    'which documents expire soon': 'documents',
    'ما المستندات التي تنتهي قريبًا': 'documents',
    'how many applications are awaiting review': 'recruitment',
    'كم طلب توظيف ينتظر المراجعة': 'recruitment',
    'what share of recorded quality checks passed': 'service_quality',
    'ما نسبة فحوص الجودة التي اجتازت الفحص': 'service_quality',
    'تكرار تأخير الخدمة والشكاوى': 'service_operations',
    'حلل التأخير والشكاوى حسب الخدمة': 'service_operations',
    'recurring service delays and complaints': 'service_operations',
    'how much did we spend on received purchases': 'inventory_purchases',
    'كم تكلفة المشتريات التي استلمناها': 'inventory_purchases',
    'what is the net profit': 'profit',
    'did we make a profit': 'profit',
    'ما صافي الربح': 'profit',
    'هل حققنا ربحًا': 'profit',
    'what is the revenue forecast': 'forecast',
    'predict revenue': 'forecast',
    'توقع المبيعات': 'forecast',
    'ما توقع الإيرادات': 'forecast',
    'توقع التدفقات النقدية': 'comprehensive_cash_flow',
    'توقع التدفق النقدي': 'comprehensive_cash_flow',
    'cash flow forecast': 'comprehensive_cash_flow',
    'cash flow forecast 7 30 90 days': 'comprehensive_cash_flow',
    'ملخص اليوم': 'daily_report',
  };
  String? resolve(String text) {
    final normalized = normalize(text);
    for (final entry in _questionAliases.entries) {
      if (normalize(entry.key) == normalized) return entry.value;
    }
    for (final e in _topics.entries) {
      if ([
        e.key,
        e.value.$1,
        e.value.$2,
      ].any((v) => normalize(v) == normalized)) {
        return e.key;
      }
    }
    return null;
  }

  Future<void> ask([String? selected]) async {
    if (busy || invalid || widget.gateway.currentUserId == null) return;
    final topic = selected ?? resolve(question.text);
    if (topic == null) {
      setState(
        () => error = t(
          'هذا السؤال غير مدعوم. اختر أحد الأسئلة أدناه؛ لن نختلق إجابة.',
          'This question is unsupported. Choose a question below; no answer will be invented.',
        ),
      );
      return;
    }
    final generation = ++epoch,
        actor = widget.gateway.currentUserId,
        from = day(widget.from),
        to = day(widget.to),
        branch = widget.branchId,
        lang = ar ? 'ar' : 'en';
    bool current() =>
        mounted &&
        !invalid &&
        generation == epoch &&
        actor == widget.gateway.currentUserId &&
        from == day(widget.from) &&
        to == day(widget.to) &&
        branch == widget.branchId &&
        lang == (ar ? 'ar' : 'en');
    setState(() {
      busy = true;
      error = null;
      question.clear();
    });
    try {
      final result = await widget.gateway.ask(
        topic: topic,
        language: lang,
        from: from,
        to: to,
        branchId: branch,
      );
      if (!current()) return;
      if (!validFreeOwnerEvidence(result, topic, from, to, branch)) {
        throw const FormatException('Invalid evidence');
      }
      setState(() {
        history.add({'topic': topic, 'answer': result});
        if (history.length > 10) history.removeAt(0);
      });
    } catch (_) {
      if (current()) {
        setState(
          () => error = t(
            'تعذّر الحصول على إجابة موثقة. تحقق من الاتصال وصلاحية المالك.',
            'Unable to obtain an evidence-backed answer. Check connection and owner access.',
          ),
        );
      }
    } finally {
      if (current()) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(t('محادثة المالك المجانية', 'Free owner chat'))),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          t(
            'أسئلة محددة من سجلات الفرع النشط للفترة المختارة فقط. ليست محادثة عامة أو توقعات. لا تنفيذ تغييرات ولا خدمات مدفوعة.',
            'Supported questions from active-branch records for the selected period only. Not general chat or forecasting. No business changes or paid services.',
          ),
        ),
        Text(
          '${MaterialLocalizations.of(context).formatMediumDate(widget.from)} — ${MaterialLocalizations.of(context).formatMediumDate(widget.to)}',
        ),
        if (invalid)
          Text(
            t(
              'تغيّرت الجلسة؛ أعد فتح المحادثة بحساب المالك.',
              'Session changed; reopen the chat with the owner account.',
            ),
          ),
        if (error != null) Text(error!),
        ...history.map((item) {
          final topic = item['topic'] as String,
              data = item['answer'] as Map<String, dynamic>,
              title = _topics[topic]!;
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    ar ? title.$1 : title.$2,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (data['state'] == 'missing_data')
                    Text(t('البيانات غير كافية', 'Insufficient data')),
                  SelectionArea(child: Text(data['answer'] as String)),
                  ...(data['citations'] as List).cast<Map>().map((citation) {
                    final fact = _facts[citation['evidence_id']]!;
                    return Text(
                      '${t('المصدر', 'Source')}: ${ar ? fact.$1 : fact.$2} · ${t('السجلات المطابقة', 'Matching records')}: ${citation['count']}',
                    );
                  }),
                  Text(
                    t(
                      'هذه الأرقام ليست الربح الفعلي. مراجعة المالك مطلوبة.',
                      'These figures are not actual profit. Owner review is required.',
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
        if (busy) const LinearProgressIndicator(),
        TextField(
          key: const ValueKey('free-owner-chat-question'),
          controller: question,
          maxLength: 500,
          enabled: !busy && !invalid,
          decoration: InputDecoration(
            labelText: t(
              'اكتب أحد الأسئلة المدعومة أدناه',
              'Enter one of the supported questions below',
            ),
          ),
          onSubmitted: (_) => ask(),
        ),
        FilledButton(
          key: const ValueKey('free-owner-chat-send'),
          onPressed: busy || invalid || widget.gateway.currentUserId == null
              ? null
              : () => ask(),
          child: Text(t('إرسال', 'Send')),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _topics.entries
              .map(
                (entry) => ActionChip(
                  label: Text(ar ? entry.value.$1 : entry.value.$2),
                  onPressed:
                      busy || invalid || widget.gateway.currentUserId == null
                      ? null
                      : () => ask(entry.key),
                ),
              )
              .toList(),
        ),
        Text(
          t(
            'تُحفظ آخر عشر إجابات في ذاكرة هذه الشاشة فقط وتُمسح عند تغيير الجلسة أو اللغة أو الفترة.',
            'Only the last ten answers remain in this screen memory; session, language or period changes clear them.',
          ),
        ),
      ],
    ),
  );
}
