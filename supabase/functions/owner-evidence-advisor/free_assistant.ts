/** Pure, bounded evidence templates. No I/O, provider, environment or execution. */
export type Fact = {
  id: string;
  value: number | null;
  unit: string;
  source: string;
  count: number;
  basis: string;
};
const catalog: Record<
  string,
  { source: string; unit: string; basis: string; ar: string; en: string }
> = {
  billed_revenue: {
    source: "business_invoices",
    unit: "EGP",
    basis: "window",
    ar: "صافي قيمة الفواتير النشطة",
    en: "Net active invoice value",
  },
  cash_net: {
    source: "business_payment_events",
    unit: "EGP",
    basis: "window",
    ar: "صافي التحصيل النقدي المسجل",
    en: "Recorded net cash collections",
  },
  card_terminal_net: {
    source: "business_payment_events",
    unit: "EGP",
    basis: "window",
    ar: "صافي التحصيل المسجل على ماكينة البطاقة",
    en: "Recorded net card-terminal collections",
  },
  recorded_expenses: {
    source: "business_expenses",
    unit: "EGP",
    basis: "window",
    ar: "المصروفات المسجلة",
    en: "Recorded expenses",
  },
  bookings: {
    source: "bookings",
    unit: "count",
    basis: "window",
    ar: "الحجوزات المسجلة",
    en: "Recorded bookings",
  },
  completed_bookings: {
    source: "bookings",
    unit: "count",
    basis: "window",
    ar: "الحجوزات المكتملة المسجلة",
    en: "Recorded completed bookings",
  },
  distinct_booking_customers: {
    source: "bookings",
    unit: "count",
    basis: "window",
    ar: "العملاء المختلفون في الحجوزات",
    en: "Distinct customers in bookings",
  },
  active_products: {
    source: "business_catalog_items",
    unit: "count",
    basis: "current_snapshot",
    ar: "المنتجات النشطة حاليًا",
    en: "Currently active products",
  },
  out_of_stock_products: {
    source: "business_catalog_items",
    unit: "count",
    basis: "current_snapshot",
    ar: "منتجات نشطة برصيد مسجل صفر حاليًا",
    en: "Active products with recorded zero stock now",
  },
  average_review_stars: {
    source: "employee_service_reviews",
    unit: "stars",
    basis: "window",
    ar: "متوسط نجوم المراجعات المسجلة",
    en: "Recorded average review stars",
  },
  loyalty_movements: {
    source: "business_loyalty_transactions",
    unit: "count",
    basis: "window",
    ar: "حركات الولاء المرتبطة بطلبات الفرع",
    en: "Order-linked loyalty movements",
  },
  coupon_redemptions: {
    source: "business_coupon_redemptions",
    unit: "count",
    basis: "window",
    ar: "مرات استخدام الكوبونات المسجلة",
    en: "Recorded coupon redemptions",
  },
  active_offers: {
    source: "business_offers",
    unit: "count",
    basis: "current_snapshot",
    ar: "العروض النشطة حاليًا",
    en: "Currently active offers",
  },
  campaign_run_count: {
    source: "get_owner_campaign_performance_for_branch",
    unit: "count",
    basis: "window",
    ar: "مرات تشغيل حملات مستهدفة صراحةً لهذا الفرع",
    en: "Runs of campaigns explicitly targeted to this branch",
  },
  campaign_recipient_count: {
    source: "get_owner_campaign_performance_for_branch",
    unit: "count",
    basis: "window",
    ar: "المستلمون المسجلون في هذه التشغيلات",
    en: "Recipients recorded for these runs",
  },
  campaign_push_accepted_count: {
    source: "get_owner_campaign_performance_for_branch",
    unit: "count",
    basis: "window",
    ar: "رسائل قبلها مزود Push",
    en: "Messages accepted by the Push provider",
  },
  campaign_device_attempt_count: {
    source: "get_owner_campaign_performance_for_branch",
    unit: "count",
    basis: "window_device_attempts",
    ar: "محاولات Push المسجلة على الأجهزة",
    en: "Recorded Push device attempts",
  },
  campaign_transient_failure_attempts: {
    source: "get_owner_campaign_performance_for_branch",
    unit: "count",
    basis: "window_device_attempts",
    ar: "محاولات فاشلة برفض مؤقت من المزود",
    en: "Device attempts with a transient provider rejection",
  },
  campaign_uncertain_failure_attempts: {
    source: "get_owner_campaign_performance_for_branch",
    unit: "count",
    basis: "window_device_attempts",
    ar: "محاولات لم يتأكد مصيرها",
    en: "Device attempts with an uncertain outcome",
  },
  campaign_unregistered_device_failures: {
    source: "get_owner_campaign_performance_for_branch",
    unit: "count",
    basis: "window_device_attempts",
    ar: "أجهزة غير مسجلة لدى مزود Push",
    en: "Unregistered device failures",
  },
  campaign_other_failure_attempts: {
    source: "get_owner_campaign_performance_for_branch",
    unit: "count",
    basis: "window_device_attempts",
    ar: "محاولات فشل أخرى",
    en: "Other failed device attempts",
  },
  campaign_in_app_open_count: {
    source: "get_owner_campaign_performance_for_branch",
    unit: "count",
    basis: "window",
    ar: "مرات فتح عنصر الحملة داخل التطبيق",
    en: "In-app campaign item opens",
  },
  campaign_in_app_open_rate_percent: {
    source: "get_owner_campaign_performance_for_branch",
    unit: "percent",
    basis: "window",
    ar: "نسبة فتح عناصر الحملة داخل التطبيق إلى المستلمين المسجلين",
    en: "In-app campaign opens as a share of recorded recipients",
  },
  campaign_coupon_redemption_orders: {
    source: "linked_coupon_redemptions",
    unit: "count",
    basis: "same_branch_accepted_recipient_30_day_post_send_non_causal",
    ar: "طلبات استخدمت كوبون الحملة بعد الإرسال بين المستلمين المقبولين",
    en: "Post-send linked-coupon orders among accepted branch recipients",
  },
  campaign_coupon_discount_amount: {
    source: "linked_coupon_redemptions",
    unit: "EGP",
    basis: "recorded_coupon_discount_not_paid_revenue",
    ar: "قيمة الخصومات المسجلة على طلبات الكوبون، وليست إيرادًا محصلًا",
    en: "Recorded coupon discounts on orders, not collected revenue",
  },
  complaints_received: {
    source: "customer_complaints",
    unit: "count",
    basis: "window",
    ar: "الشكاوى المسجلة خلال الفترة",
    en: "Complaints recorded in the period",
  },
  documents_expiring_30d: {
    source: "business_documents",
    unit: "count",
    basis: "current_snapshot",
    ar: "المستندات التي تنتهي خلال 30 يومًا",
    en: "Documents expiring within 30 days",
  },
  pending_recruitment: {
    source: "private.recruitment_applications",
    unit: "count",
    basis: "window",
    ar: "طلبات التوظيف قيد المراجعة",
    en: "Recruitment applications awaiting review",
  },
  quality_pass_rate: {
    source: "private.service_quality_checks",
    unit: "percent",
    basis: "window",
    ar: "نسبة فحوص الجودة المسجلة التي اجتازت الفحص",
    en: "Recorded service-quality check pass rate",
  },
  service_delay_pattern_services: {
    source: "get_owner_service_operations_patterns",
    unit: "count",
    basis: "equal_period_minimum_5",
    ar: "الخدمات ذات عينة كافية لمقارنة التأخير الفعلي",
    en: "Services with enough samples to compare recorded delay",
  },
  service_delay_worsening_services: {
    source: "get_owner_service_operations_patterns",
    unit: "count",
    basis: "equal_period_minimum_5",
    ar: "خدمات ارتفعت فيها نسبة بدء الخدمة بعد الموعد",
    en: "Services with a higher late-start share",
  },
  service_complaint_pattern_services: {
    source: "get_owner_service_operations_patterns",
    unit: "count",
    basis: "equal_period_minimum_5",
    ar: "الخدمات ذات عينة كافية لمقارنة الشكاوى",
    en: "Services with enough samples to compare complaints",
  },
  service_complaint_worsening_services: {
    source: "get_owner_service_operations_patterns",
    unit: "count",
    basis: "equal_period_minimum_5",
    ar: "خدمات ارتفع فيها معدل الشكاوى لكل 100 خدمة مكتملة",
    en: "Services with a higher complaint rate per 100 completions",
  },
  received_purchase_costs: {
    source: "public.business_purchase_orders",
    unit: "EGP",
    basis: "window",
    ar: "تكلفة أوامر الشراء المستلمة والمسجلة",
    en: "Recorded cost of received purchase orders",
  },
  confirmed_net_profit: {
    source: "get_owner_finance_profit_assessment",
    unit: "EGP",
    basis: "window",
    ar: "صافي الربح التشغيلي المؤكد من سجلات الفترة",
    en: "Confirmed net operating profit from period ledgers",
  },
  confirmed_profit_basis_revenue: {
    source: "get_owner_finance_profit_assessment",
    unit: "EGP",
    basis: "window",
    ar: "الإيراد المؤكد قبل الضريبة المستخدم في تقييم الربح",
    en: "Confirmed ex-tax revenue used by the profit assessment",
  },
  revenue_forecast_next_4w: {
    source: "owner_evidence_theil_sen_weekly_series",
    unit: "EGP",
    basis: "projection_next_4_weeks",
    ar: "تقدير إيراد الأسابيع الأربعة التالية",
    en: "Estimated revenue for the next four weeks",
  },
  revenue_trend_deviation_12w: {
    source: "owner_evidence_theil_sen_weekly_series",
    unit: "EGP",
    basis: "historical_trend_deviation_not_interval",
    ar: "الانحراف الوسيط لإيراد الأسابيع عن الاتجاه التاريخي",
    en: "Median historical revenue deviation from trend",
  },
  cash_collections_projection_next_4w: {
    source: "owner_evidence_theil_sen_weekly_series",
    unit: "EGP",
    basis: "projection_next_4_weeks",
    ar: "تقدير التحصيل النقدي المسجل للأسابيع الأربعة التالية",
    en: "Estimated recorded cash collections for the next four weeks",
  },
  cash_trend_deviation_12w: {
    source: "owner_evidence_theil_sen_weekly_series",
    unit: "EGP",
    basis: "historical_trend_deviation_not_interval",
    ar: "الانحراف الوسيط للتحصيل المسجل عن الاتجاه التاريخي",
    en: "Median historical recorded-collection deviation from trend",
  },
  till_cash_flow_projection_next_4w: {
    source: "owner_evidence_theil_sen_till_flow_series",
    unit: "EGP",
    basis: "projection_next_4_weeks",
    ar: "تقدير صافي حركة صندوق الوردية لأربعة أسابيع",
    en: "Estimated net shift-till flow for the next four weeks",
  },
  till_trend_deviation_12w: {
    source: "owner_evidence_theil_sen_till_flow_series",
    unit: "EGP",
    basis: "historical_trend_deviation_not_interval",
    ar: "الانحراف الوسيط لصافي الصندوق عن الاتجاه التاريخي",
    en: "Median historical net-till-flow deviation from trend",
  },
  cashflow_opening_cash: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "owner_attested_latest_24h", ar: "رصيد النقدية المسجل بواسطة المالك", en: "Owner-attested cash balance" },
  cashflow_opening_bank: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "owner_attested_latest_24h", ar: "رصيد البنك المسجل بواسطة المالك", en: "Owner-attested bank balance" },
  cashflow_revenue_7d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "partial_7d", ar: "الإيراد المفوتر المتوقع خلال 7 أيام", en: "Expected invoiced revenue over 7 days" },
  cashflow_collections_7d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "partial_7d", ar: "إجمالي التحصيل المتوقع خلال 7 أيام", en: "Expected total collections over 7 days" },
  cashflow_cash_7d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "partial_7d", ar: "التحصيل النقدي المتوقع خلال 7 أيام", en: "Expected cash collections over 7 days" },
  cashflow_fixed_7d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "partial_7d", ar: "المصروفات الثابتة المعروفة خلال 7 أيام", en: "Known fixed expenses over 7 days" },
  cashflow_variable_7d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "partial_7d", ar: "المصروفات المتغيرة المتوقعة خلال 7 أيام", en: "Expected variable expenses over 7 days" },
  cashflow_liquidity_7d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "partial_7d", ar: "السيولة المعروفة المتوقعة بعد 7 أيام", en: "Projected known liquidity after 7 days" },
  cashflow_deficit_7d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "count", basis: "partial_7d_alert_indicator", ar: "مؤشر عجز محتمل خلال 7 أيام؛ ليس إثباتًا", en: "Possible 7-day deficit indicator; not a finding" },
  cashflow_revenue_30d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "partial_30d", ar: "الإيراد المفوتر المتوقع خلال 30 يومًا", en: "Expected invoiced revenue over 30 days" },
  cashflow_collections_30d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "partial_30d", ar: "إجمالي التحصيل المتوقع خلال 30 يومًا", en: "Expected total collections over 30 days" },
  cashflow_cash_30d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "partial_30d", ar: "التحصيل النقدي المتوقع خلال 30 يومًا", en: "Expected cash collections over 30 days" },
  cashflow_fixed_30d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "partial_30d", ar: "المصروفات الثابتة المعروفة خلال 30 يومًا", en: "Known fixed expenses over 30 days" },
  cashflow_variable_30d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "partial_30d", ar: "المصروفات المتغيرة المتوقعة خلال 30 يومًا", en: "Expected variable expenses over 30 days" },
  cashflow_liquidity_30d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "partial_30d", ar: "السيولة المعروفة المتوقعة بعد 30 يومًا", en: "Projected known liquidity after 30 days" },
  cashflow_deficit_30d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "count", basis: "partial_30d_alert_indicator", ar: "مؤشر عجز محتمل خلال 30 يومًا؛ ليس إثباتًا", en: "Possible 30-day deficit indicator; not a finding" },
  cashflow_revenue_90d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "partial_90d", ar: "الإيراد المفوتر المتوقع خلال 90 يومًا", en: "Expected invoiced revenue over 90 days" },
  cashflow_collections_90d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "partial_90d", ar: "إجمالي التحصيل المتوقع خلال 90 يومًا", en: "Expected total collections over 90 days" },
  cashflow_cash_90d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "partial_90d", ar: "التحصيل النقدي المتوقع خلال 90 يومًا", en: "Expected cash collections over 90 days" },
  cashflow_fixed_90d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "partial_90d", ar: "المصروفات الثابتة المعروفة خلال 90 يومًا", en: "Known fixed expenses over 90 days" },
  cashflow_variable_90d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "partial_90d", ar: "المصروفات المتغيرة المتوقعة خلال 90 يومًا", en: "Expected variable expenses over 90 days" },
  cashflow_liquidity_90d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "partial_90d", ar: "السيولة المعروفة المتوقعة بعد 90 يومًا", en: "Projected known liquidity after 90 days" },
  cashflow_deficit_90d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "count", basis: "partial_90d_alert_indicator", ar: "مؤشر عجز محتمل خلال 90 يومًا؛ ليس إثباتًا", en: "Possible 90-day deficit indicator; not a finding" },
  cashflow_payroll_unknown_30d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "payment_timing_unknown_30d", ar: "رواتب معتمدة وموعد صرفها غير مسجل", en: "Approved payroll with no recorded payment date" },
  cashflow_employee_commission_unknown_30d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "payment_timing_unknown_30d", ar: "عمولات موظفين وتوقيت صرفها غير مسجل", en: "Employee commissions with no recorded payout timing" },
  cashflow_purchase_unknown_30d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "payment_timing_unknown_30d", ar: "مشتريات وتوقيت دفعها غير مسجل", en: "Purchases with no recorded payment timing" },
  cashflow_operational_commission_unknown_30d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "payment_timing_unknown_30d", ar: "عمولات تشغيلية مسجلة دون سجل صرف", en: "Operational commissions without a payout ledger" },
  cashflow_unpaid_expenses_unknown_30d: { source: "get_owner_comprehensive_cash_flow_forecast", unit: "EGP", basis: "due_date_unknown_or_after_30d", ar: "مصروفات غير مدفوعة بلا موعد أو خارج 30 يومًا", en: "Unpaid expenses without a date or due after 30 days" },
  confirmed_profit_run_rate_next_4w: {
    source: "get_owner_finance_profit_assessment",
    unit: "EGP",
    basis: "projection_next_4_weeks",
    ar: "وتيرة الربح المؤكد لأربعة أسابيع وفق متوسط 12 أسبوعًا",
    en: "Four-week confirmed-profit run rate from the 12-week average",
  },
  refund_review_rate: {
    source: "get_owner_operational_assistant_analytics",
    unit: "percent",
    basis: "window",
    ar: "نسبة مبالغ الاسترداد إلى مبالغ البيع المسجلة",
    en: "Recorded refunds as a share of recorded sales",
  },
  refund_review_events: {
    source: "get_owner_operational_assistant_analytics",
    unit: "count",
    basis: "window",
    ar: "عمليات استرداد تستحق مراجعة النمط الإجمالي",
    en: "Refund events meeting the aggregate review threshold",
  },
  refund_payment_events: {
    source: "get_owner_operational_assistant_analytics",
    unit: "count",
    basis: "window",
    ar: "حركات الاسترداد المسجلة",
    en: "Recorded refund events",
  },
  sale_payment_events: {
    source: "get_owner_operational_assistant_analytics",
    unit: "count",
    basis: "window",
    ar: "حركات البيع المسجلة",
    en: "Recorded sale events",
  },
  till_variance_review_shifts: {
    source: "get_owner_till_variance_review_analytics",
    unit: "count",
    basis: "window",
    ar: "ورديات مغلقة بفارق نقدي أكبر من جنيه واحد للمراجعة",
    en: "Sealed shifts with a cash variance over EGP 1 to review",
  },
  till_variance_review_amount_abs: {
    source: "get_owner_till_variance_review_analytics",
    unit: "EGP",
    basis: "window",
    ar: "إجمالي القيمة المطلقة لفروق الصندوق المسجلة",
    en: "Total absolute recorded till variance",
  },
  transaction_review_case_count: {
    source: "get_owner_financial_review_case_counts",
    unit: "count",
    basis: "selected_branch_period",
    ar: "إشارات المراجعة المحفوظة على مستوى المعاملة",
    en: "Saved transaction-level review signals",
  },
  transaction_review_open_count: {
    source: "get_owner_financial_review_case_counts",
    unit: "count",
    basis: "selected_branch_period",
    ar: "حالات المراجعة المفتوحة",
    en: "Open transaction review cases",
  },
  transaction_review_high_open_count: {
    source: "get_owner_financial_review_case_counts",
    unit: "count",
    basis: "selected_branch_period",
    ar: "حالات المراجعة المفتوحة عالية الخطورة",
    en: "Open high-severity transaction review cases",
  },
  customer_segment_customers: {
    source: "get_owner_operational_assistant_analytics",
    unit: "count",
    basis: "window",
    ar: "عملاء عينة شرائح الزيارات المكتملة",
    en: "Customers in completed-visit segment sample",
  },
  customer_segment_repeat: {
    source: "get_owner_operational_assistant_analytics",
    unit: "count",
    basis: "window",
    ar: "عملاء بزيارتين إلى أربع زيارات مكتملة",
    en: "Customers with two to four completed visits",
  },
  customer_segment_frequent: {
    source: "get_owner_operational_assistant_analytics",
    unit: "count",
    basis: "window",
    ar: "عملاء بخمس زيارات مكتملة فأكثر",
    en: "Customers with five or more completed visits",
  },
  customer_lifecycle_sample: {
    source: "get_owner_operational_assistant_analytics",
    unit: "count",
    basis: "branch_history_as_of_window_end",
    ar: "عينة العملاء ذوي زيارة مكتملة في الفرع حتى نهاية الفترة",
    en: "Customers with a completed visit at this branch by period end",
  },
  customer_lifecycle_active_90d: {
    source: "get_owner_operational_assistant_analytics",
    unit: "count",
    basis: "last_completed_booking_0_to_90_days",
    ar: "آخر زيارة مكتملة خلال 90 يومًا",
    en: "Last completed visit within 90 days",
  },
  customer_lifecycle_at_risk_91_180d: {
    source: "get_owner_operational_assistant_analytics",
    unit: "count",
    basis: "last_completed_booking_91_to_180_days",
    ar: "آخر زيارة مكتملة منذ 91 إلى 180 يومًا",
    en: "Last completed visit 91 to 180 days ago",
  },
  customer_lifecycle_lapsed_over_180d: {
    source: "get_owner_operational_assistant_analytics",
    unit: "count",
    basis: "last_completed_booking_over_180_days",
    ar: "آخر زيارة مكتملة منذ أكثر من 180 يومًا",
    en: "Last completed visit more than 180 days ago",
  },
  inventory_review_products: {
    source: "get_owner_operational_assistant_analytics",
    unit: "count",
    basis: "rolling_28_days",
    ar: "منتجات تستحق مراجعة إعادة الطلب",
    en: "Products to review for replenishment",
  },
  inventory_review_units_14d: {
    source: "get_owner_operational_assistant_analytics",
    unit: "count",
    basis: "rolling_28_days",
    ar: "وحدات مرجعية لهدف تغطية 14 يومًا",
    en: "Units in a 14-day coverage review target",
  },
  staffing_peak_bookings_per_hour: {
    source: "get_owner_operational_assistant_analytics",
    unit: "count",
    basis: "window",
    ar: "أعلى عدد حجوزات تبدأ في ساعة واحدة",
    en: "Peak bookings scheduled to start in one hour",
  },
  staffing_peak_hour: {
    source: "get_owner_operational_assistant_analytics",
    unit: "count",
    basis: "window",
    ar: "ساعة الذروة المحلية (0–23)",
    en: "Peak local hour (0–23)",
  },
  staffing_assignment_coverage: {
    source: "get_owner_operational_assistant_analytics",
    unit: "percent",
    basis: "window",
    ar: "نسبة الحجوزات ذات موظف مسند",
    en: "Share of bookings with assigned staff",
  },
  till_recorded_cash_net: {
    source: "get_owner_operational_assistant_analytics",
    unit: "EGP",
    basis: "window",
    ar: "صافي النقد المسجل في الدفعات النقدية",
    en: "Net cash recorded in cash payment events",
  },
  till_recorded_cash_movements_net: {
    source: "get_owner_operational_assistant_analytics",
    unit: "EGP",
    basis: "window",
    ar: "صافي حركات النقد المسجلة بالوردية",
    en: "Net cash movements recorded in shifts",
  },
  till_partial_net_flow: {
    source: "get_owner_operational_assistant_analytics",
    unit: "EGP",
    basis: "window",
    ar: "صافي حركة النقد الجزئية المسجلة بالصندوق",
    en: "Partial recorded till cash flow",
  },
  expense_overdue_amount: {
    source: "get_owner_cash_commitment_review",
    unit: "EGP",
    basis: "current_horizon",
    ar: "مصروفات مسجلة تجاوزت موعدها",
    en: "Recorded expenses past due",
  },
  expense_due_30d_amount: {
    source: "get_owner_cash_commitment_review",
    unit: "EGP",
    basis: "current_horizon",
    ar: "مصروفات تستحق خلال 30 يومًا",
    en: "Expenses due within 30 days",
  },
  expense_due_later_amount: {
    source: "get_owner_cash_commitment_review",
    unit: "EGP",
    basis: "current_horizon",
    ar: "مصروفات تستحق بعد 30 يومًا",
    en: "Expenses due after 30 days",
  },
  expense_unknown_due_amount: {
    source: "get_owner_cash_commitment_review",
    unit: "EGP",
    basis: "current_horizon",
    ar: "مصروفات بلا موعد استحقاق مسجل",
    en: "Expenses with no recorded due date",
  },
  payroll_unknown_due_amount: {
    source: "get_owner_cash_commitment_review",
    unit: "EGP",
    basis: "current_horizon",
    ar: "رواتب معتمدة غير مسددة مسجلة بلا موعد استحقاق مؤكد",
    en: "Approved payroll recorded as unpaid with no verified due date",
  },
};
function object(value: unknown): Record<string, unknown> {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw Error("Invalid evidence");
  }
  return value as Record<string, unknown>;
}
export function factsFrom(value: unknown): Fact[] {
  const rows = object(value).metrics;
  if (!Array.isArray(rows) || rows.length > 32) throw Error("Invalid evidence");
  const facts: Fact[] = [];
  for (const raw of rows) {
    const row = object(raw);
    if (typeof row.code !== "string") throw Error("Invalid evidence");
    if (!Object.hasOwn(catalog, row.code)) continue;
    const c = catalog[row.code];
    if (
      facts.some((f) => f.id === row.code) || row.source !== c.source ||
      row.unit !== c.unit || row.basis !== c.basis ||
      !Number.isSafeInteger(row.count) || Number(row.count) < 0 ||
      !(row.value === null ||
        typeof row.value === "number" && Number.isFinite(row.value))
    ) throw Error("Invalid evidence");
    if (
      row.value !== null &&
      (c.unit === "count" &&
          (!Number.isSafeInteger(row.value) || Number(row.value) < 0) ||
        c.unit === "stars" &&
          (Number(row.value) < 1 || Number(row.value) > 5) ||
        c.unit === "percent" &&
          (Number(row.value) < 0 || Number(row.value) > 100))
    ) throw Error("Invalid evidence");
    facts.push({
      id: row.code,
      value: row.value as number | null,
      unit: c.unit,
      source: c.source,
      count: Number(row.count),
      basis: c.basis,
    });
  }
  return facts;
}
const topics = {
  daily_report: {
    ar: "التقرير اليومي الذكي",
    en: "Daily operating report",
    ids: [
      "billed_revenue",
      "cash_net",
      "recorded_expenses",
      "confirmed_net_profit",
      "bookings",
      "completed_bookings",
      "out_of_stock_products",
      "average_review_stars",
      "complaints_received",
      "documents_expiring_30d",
    ],
  },
  summary: {
    ar: "ملخص النشاط",
    en: "Business summary",
    ids: Object.entries(catalog).filter(([id, item]) =>
      ![
        "get_owner_operational_assistant_analytics",
        "get_owner_till_variance_review_analytics",
        "get_owner_cash_commitment_review",
        "get_owner_campaign_performance_for_branch",
        "get_owner_financial_review_case_counts",
        "get_owner_comprehensive_cash_flow_forecast",
        "get_owner_service_operations_patterns",
        "linked_coupon_redemptions",
      ].includes(item.source) &&
      ![
        "confirmed_profit_basis_revenue",
        "revenue_forecast_next_4w",
        "revenue_trend_deviation_12w",
        "cash_collections_projection_next_4w",
        "cash_trend_deviation_12w",
        "till_cash_flow_projection_next_4w",
        "till_trend_deviation_12w",
        "confirmed_profit_run_rate_next_4w",
      ].includes(id)
    ).map(([id]) => id),
  },
  billing: {
    ar: "إجمالي الفواتير",
    en: "Invoice totals",
    ids: ["billed_revenue"],
  },
  collections: {
    ar: "التحصيل النقدي",
    en: "Cash collections",
    ids: ["cash_net"],
  },
  expenses: {
    ar: "المصروفات المسجلة",
    en: "Recorded expenses",
    ids: ["recorded_expenses"],
  },
  stock: {
    ar: "المخزون الحالي",
    en: "Current stock",
    ids: ["active_products", "out_of_stock_products"],
  },
  bookings: {
    ar: "ملخص الحجوزات",
    en: "Booking summary",
    ids: ["bookings", "completed_bookings", "distinct_booking_customers"],
  },
  reviews: {
    ar: "ملخص المراجعات",
    en: "Review summary",
    ids: ["average_review_stars"],
  },
  card_collections: {
    ar: "تحصيل ماكينة البطاقة",
    en: "Card-terminal collections",
    ids: ["card_terminal_net"],
  },
  loyalty_marketing: {
    ar: "حركة الولاء والكوبونات",
    en: "Loyalty and coupon activity",
    ids: [
      "loyalty_movements",
      "coupon_redemptions",
      "active_offers",
      "customer_segment_repeat",
      "customer_segment_frequent",
      "customer_lifecycle_sample",
      "customer_lifecycle_active_90d",
      "customer_lifecycle_at_risk_91_180d",
      "customer_lifecycle_lapsed_over_180d",
      "campaign_run_count",
      "campaign_recipient_count",
      "campaign_push_accepted_count",
      "campaign_device_attempt_count",
      "campaign_transient_failure_attempts",
      "campaign_uncertain_failure_attempts",
      "campaign_unregistered_device_failures",
      "campaign_other_failure_attempts",
      "campaign_in_app_open_count",
      "campaign_in_app_open_rate_percent",
      "campaign_coupon_redemption_orders",
      "campaign_coupon_discount_amount",
    ],
  },
  complaints: {
    ar: "الشكاوى المسجلة",
    en: "Recorded complaints",
    ids: ["complaints_received"],
  },
  documents: {
    ar: "المستندات قريبة الانتهاء",
    en: "Upcoming document expiries",
    ids: ["documents_expiring_30d"],
  },
  recruitment: {
    ar: "طلبات التوظيف المعلقة",
    en: "Pending recruitment applications",
    ids: ["pending_recruitment"],
  },
  service_quality: {
    ar: "فحوص جودة الخدمة",
    en: "Service quality checks",
    ids: ["quality_pass_rate"],
  },
  service_operations: {
    ar: "تكرار تأخير الخدمة والشكاوى",
    en: "Recurring service delays and complaints",
    ids: [
      "service_delay_pattern_services",
      "service_delay_worsening_services",
      "service_complaint_pattern_services",
      "service_complaint_worsening_services",
    ],
  },
  inventory_purchases: {
    ar: "المشتريات المستلمة",
    en: "Received purchases",
    ids: ["received_purchase_costs"],
  },
  profit: {
    ar: "هل الربح الفعلي متاح؟",
    en: "Is actual profit available?",
    ids: ["confirmed_net_profit"],
  },
  what_if: {
    ar: "محاكاة قرار مالي What-if",
    en: "Financial What-if scenario",
    ids: ["confirmed_profit_basis_revenue", "confirmed_net_profit"],
  },
  forecast: {
    ar: "هل توقع الإيرادات متاح؟",
    en: "Is a revenue forecast available?",
    ids: [
      "revenue_forecast_next_4w",
      "revenue_trend_deviation_12w",
      "cash_collections_projection_next_4w",
      "cash_trend_deviation_12w",
      "till_cash_flow_projection_next_4w",
      "till_trend_deviation_12w",
      "confirmed_profit_run_rate_next_4w",
    ],
  },
  suspicious_activity: {
    ar: "مراجعة أنماط الاسترداد",
    en: "Refund activity review",
    ids: [
      "refund_review_rate",
      "refund_review_events",
      "refund_payment_events",
      "sale_payment_events",
      "till_variance_review_shifts",
      "till_variance_review_amount_abs",
      "transaction_review_case_count",
      "transaction_review_open_count",
      "transaction_review_high_open_count",
    ],
  },
  customer_segments: {
    ar: "شرائح العملاء حسب التكرار وحداثة الزيارة",
    en: "Customer segments by visit frequency and recency",
    ids: [
      "customer_segment_customers",
      "customer_segment_repeat",
      "customer_segment_frequent",
      "customer_lifecycle_sample",
      "customer_lifecycle_active_90d",
      "customer_lifecycle_at_risk_91_180d",
      "customer_lifecycle_lapsed_over_180d",
    ],
  },
  inventory_recommendations: {
    ar: "مراجعة احتياج المخزون",
    en: "Inventory replenishment review",
    ids: ["inventory_review_products", "inventory_review_units_14d"],
  },
  staffing: {
    ar: "ضغط الحجوزات وتوزيع العمالة",
    en: "Booking pressure and staffing coverage",
    ids: [
      "staffing_peak_bookings_per_hour",
      "staffing_peak_hour",
      "staffing_assignment_coverage",
    ],
  },
  cash_flow: {
    ar: "حركة النقد المسجلة بالوردية",
    en: "Recorded shift cash flow",
    ids: [
      "till_recorded_cash_net",
      "till_recorded_cash_movements_net",
      "till_partial_net_flow",
    ],
  },
  cash_commitments: {
    ar: "الالتزامات المسجلة ومواعيد الاستحقاق",
    en: "Recorded expenses and due dates",
    ids: [
      "expense_overdue_amount",
      "expense_due_30d_amount",
      "expense_due_later_amount",
      "expense_unknown_due_amount",
      "payroll_unknown_due_amount",
    ],
  },
  comprehensive_cash_flow: {
    ar: "توقع التدفق النقدي الشامل 7 و30 و90 يومًا",
    en: "Comprehensive 7, 30 and 90-day cash-flow outlook",
    ids: [
      "cashflow_opening_cash", "cashflow_opening_bank",
      "cashflow_revenue_7d", "cashflow_collections_7d", "cashflow_cash_7d", "cashflow_fixed_7d", "cashflow_variable_7d", "cashflow_liquidity_7d", "cashflow_deficit_7d",
      "cashflow_revenue_30d", "cashflow_collections_30d", "cashflow_cash_30d", "cashflow_fixed_30d", "cashflow_variable_30d", "cashflow_liquidity_30d", "cashflow_deficit_30d",
      "cashflow_revenue_90d", "cashflow_collections_90d", "cashflow_cash_90d", "cashflow_fixed_90d", "cashflow_variable_90d", "cashflow_liquidity_90d", "cashflow_deficit_90d",
      "cashflow_payroll_unknown_30d", "cashflow_employee_commission_unknown_30d", "cashflow_purchase_unknown_30d", "cashflow_unpaid_expenses_unknown_30d",
      "cashflow_operational_commission_unknown_30d",
    ],
  },
} as const;
type Topic = keyof typeof topics;
const questionAliases: Partial<Record<Topic, readonly string[]>> = {
  daily_report: ["daily report", "التقرير اليومي", "ملخص اليوم"],
  billing: [
    "total sales",
    "how much did we sell",
    "كم المبيعات",
    "إجمالي المبيعات",
  ],
  collections: [
    "how much cash did we collect",
    "how much did we collect",
    "what have we collected",
    "كم حصلنا نقدًا",
    "ما صافي التحصيل",
  ],
  card_collections: [
    "how much did the card terminal collect",
    "كم جمعنا على ماكينة البطاقة",
  ],
  loyalty_marketing: [
    "how many loyalty movements and coupon redemptions",
    "ما حركة الولاء واستخدام الكوبونات",
  ],
  complaints: ["how many complaints were received", "كم شكوى وردت خلال الفترة"],
  documents: ["which documents expire soon", "ما المستندات التي تنتهي قريبًا"],
  recruitment: [
    "how many applications are awaiting review",
    "كم طلب توظيف ينتظر المراجعة",
  ],
  service_quality: [
    "what share of recorded quality checks passed",
    "ما نسبة فحوص الجودة التي اجتازت الفحص",
  ],
  service_operations: [
    "recurring service delays and complaints",
    "service delays and complaints",
    "تكرار تأخير الخدمة والشكاوى",
    "حلل التأخير والشكاوى حسب الخدمة",
  ],
  inventory_purchases: [
    "how much did we spend on received purchases",
    "كم تكلفة المشتريات التي استلمناها",
  ],
  suspicious_activity: [
    "suspicious transactions",
    "راجع العمليات المشبوهة",
    "راجع الاستردادات غير المعتادة",
  ],
  profit: [
    "what is the net profit",
    "did we make a profit",
    "ما صافي الربح",
    "هل حققنا ربحًا",
  ],
  forecast: [
    "what is the revenue forecast",
    "predict revenue",
    "توقع المبيعات",
    "ما توقع الإيرادات",
  ],
  customer_segments: [
    "customer segments",
    "شرائح العملاء",
    "حلل شرائح العملاء",
  ],
  inventory_recommendations: [
    "what should we reorder",
    "ما المنتجات التي نراجع إعادة طلبها",
    "توصية شراء المخزون",
  ],
  staffing: ["staffing needs", "احتياج العمالة", "ضغط الحجوزات والعمالة"],
  cash_flow: ["cash flow", "التدفق النقدي", "حركة النقد بالوردية"],
  cash_commitments: [
    "upcoming expenses",
    "الالتزامات القادمة",
    "المصروفات المستحقة القادمة",
  ],
  comprehensive_cash_flow: [
    "cash flow forecast",
    "cash flow forecast 7 30 90 days",
    "توقع التدفقات النقدية",
    "توقع التدفق النقدي",
    "توقع السيولة 7 30 90 يوم",
  ],
};
const normalize = (s: string) =>
  s.trim().toLocaleLowerCase("en").replace(/[؟?!.،,]+$/u, "").replace(
    /\s+/gu,
    " ",
  );
export const supportedQuestions = Object.entries(topics).map(([topic, t]) => ({
  topic,
  ar: t.ar,
  en: t.en,
}));
export const limitations = [
  "active_default_branch_only",
  "incomplete_costs_no_actual_profit",
  "gateway_fees_unavailable",
  "stock_is_current_not_historical",
  "workload_is_booking_count_not_employee_productivity",
  "reviews_may_be_small_or_unrepresentative",
  "no_marketing_attribution",
  "no_forecast_or_causal_inference",
  "forecast_limited_12_week_history",
  "documents_are_company_wide",
  "loyalty_metrics_cover_order_linked_movements",
  "quality_checks_are_not_employee_scores",
  "purchases_are_received_records_not_recommendations",
  "suggested_units_are_review_quantities_not_purchase_orders",
  "uses_recorded_pos_sale_and_service_use_movements_only",
  "requires_five_movements_across_three_days_per_product",
  "current_stock_snapshot_is_compared_with_recent_usage",
];
export function answerEvidence(
  raw: unknown,
  question: string,
  language: "ar" | "en",
) {
  if (question.length > 500) return null;
  const key = normalize(question);
  const topic = (Object.keys(topics) as Topic[]).find((k) =>
    [k, topics[k].ar, topics[k].en, ...(questionAliases[k] ?? [])].some((s) =>
      normalize(s) === key
    )
  );
  if (!topic) return null;
  const facts = factsFrom(raw);
  if (facts.length === 0) return null; // No claimed capability without actual authorized evidence.
  const required = topics[topic].ids as readonly string[];
  if (required.some((id) => !facts.some((f) => f.id === id))) return null;
  const used = facts.filter((f) => required.includes(f.id));
  const ar = language === "ar";
  const unavailable = ar
    ? "غير متاح من الأدلة الحالية"
    : "Unavailable from current evidence";
  const lines = used.map((f) => {
    const c = catalog[f.id];
    const unit = f.unit === "EGP"
      ? (ar ? "جنيه مصري" : "EGP")
      : f.unit === "stars"
      ? (ar ? "نجوم" : "stars")
      : f.unit === "percent"
      ? "%"
      : "";
    const value = f.value === null
      ? unavailable
      : new Intl.NumberFormat(ar ? "ar-EG" : "en-GB", {
        maximumFractionDigits: 20,
      }).format(f.value) + (unit ? " " + unit : "");
    const basis = f.basis === "current_snapshot"
      ? (ar
        ? "لقطة حالية وليست بيانات تاريخية"
        : "current snapshot, not historical")
      : (ar ? "الفترة المختارة" : "selected period");
    return `${ar ? c.ar : c.en}: ${value} (${basis}).`;
  });
  if (topic === "profit") {
    const profit = used.find((f) => f.id === "confirmed_net_profit");
    lines.push(
      profit?.value === null
        ? ar
          ? "لم يؤكد تقييم سجلات التكلفة والضريبة والرواتب والمصروفات اكتمال التغطية؛ لذلك لا أعرض صافي ربح تقديريًا. راجع العوائق في لوحة الربح."
          : "The recorded cost, tax, payroll and expense coverage is not confirmed complete; no estimated net profit is shown. Review the blockers in the profit dashboard."
        : ar
        ? "هذا صافي الربح التشغيلي المسجل للفترة بعد اكتمال تغطية التقييم، وليس رصيدًا نقديًا أو ضمانًا ضريبيًا."
        : "This is recorded net operating profit for the period after coverage passed; it is not cash balance or a tax determination.",
    );
  } else if (topic === "forecast") {
    lines.push(
      ar
        ? "الإيراد والتحصيل وصافي صندوق الوردية تقديرات خطية متينة على 12 أسبوعًا مكتملًا، وتُحجب إن كانت العينة أقل من 40 سجلًا أو النشاط أقل من 8 أسابيع. الانحراف المعروض هو وسيط ابتعاد الأسابيع السابقة عن الاتجاه، وليس نطاق ثقة أو توقعًا مضمونًا. الربح متوسط حسابي لوتيرة 12 أسبوعًا ولا يُحسب إلا بتأكيد تقييم الربح. توقع الصندوق جزئي ولا يشمل الحسابات البنكية أو كل المصروفات والرواتب."
        : "Revenue, collections and net shift-till flow are robust linear estimates from 12 complete weeks; they are withheld below 40 records or 8 active weeks. The displayed deviation is the median historical distance from trend, not a confidence interval or guaranteed range. Profit is a 12-week average run rate and is shown only when the profit assessment is confirmed. Till flow is partial and excludes bank accounts and many expenses/payroll.",
    );
  } else if (topic === "stock") {
    lines.push(
      ar
        ? "تحقق من الجرد الفعلي قبل أي قرار شراء. هذه ليست توقعات للطلب."
        : "Verify physical stock before purchasing. This is not a demand forecast.",
    );
  } else if (topic === "bookings") {
    lines.push(
      ar
        ? "عدد الحجوزات لا يقيس إنتاجية الموظفين، ولا يشمل جميع زيارات الاستقبال المباشر."
        : "Booking counts do not measure employee productivity or include every walk-in visit.",
    );
  } else if (topic === "reviews") {
    lines.push(
      ar
        ? "قد تكون المراجعات قليلة أو غير ممثلة لجميع العملاء؛ لا تستنتج منها أداء كل موظف."
        : "Reviews may be few or unrepresentative; do not infer each employee's performance.",
    );
  } else if (topic === "loyalty_marketing") {
    lines.push(
      ar
        ? "هذه أعداد حركات واستخدامات مسجلة فقط؛ لا تثبت ولاء العملاء أو أثر الحملة على الإيراد."
        : "These are recorded movement and usage counts only; they do not prove customer retention or campaign revenue impact.",
    );
    const lifecycleSample = used.find((f) =>
      f.id === "customer_lifecycle_sample"
    )?.value;
    const lifecycleActive = used.find((f) =>
      f.id === "customer_lifecycle_active_90d"
    )?.value;
    const lifecycleRisk = used.find((f) =>
      f.id === "customer_lifecycle_at_risk_91_180d"
    )?.value;
    const lifecycleLapsed = used.find((f) =>
      f.id === "customer_lifecycle_lapsed_over_180d"
    )?.value;
    if (
      lifecycleSample === null || lifecycleActive === null ||
      lifecycleRisk === null || lifecycleLapsed === null
    ) {
      lines.push(
        ar
          ? "أعداد شرائح حداثة الزيارة محجوبة عندما يقل إجمالي العينة أو أي شريحة عن 20 عميلًا؛ لا نكشف الأعداد الصغيرة ولا ننشئ قائمة مستهدفين."
          : "Visit-recency counts are withheld when the total sample or any segment is below 20 customers; small counts are suppressed and no audience list is created.",
      );
    } else if (
      lifecycleSample !== undefined && lifecycleActive !== undefined &&
      lifecycleRisk !== undefined && lifecycleLapsed !== undefined
    ) {
      lines.push(
        ar
          ? `للمراجعة التسويقية فقط: من عينة ${lifecycleSample} عميلًا لهم زيارة مكتملة في الفرع حتى نهاية الفترة، ${lifecycleActive} زاروا خلال 90 يومًا، ${lifecycleRisk} منذ 91–180 يومًا، و${lifecycleLapsed} منذ أكثر من 180 يومًا. هذا لا يثبت الموافقة التسويقية أو أهلية الإرسال.`
          : `Marketing review only: among ${lifecycleSample} customers with a completed visit at this branch by period end, ${lifecycleActive} visited within 90 days, ${lifecycleRisk} 91–180 days ago, and ${lifecycleLapsed} more than 180 days ago. This does not prove marketing consent or dispatch eligibility.`,
      );
    }
    const campaignRuns = used.find((f) => f.id === "campaign_run_count")?.value;
    const campaignRecipients = used.find((f) =>
      f.id === "campaign_recipient_count"
    )?.value;
    const pushAccepted = used.find((f) =>
      f.id === "campaign_push_accepted_count"
    )?.value;
    const inAppOpens = used.find((f) => f.id === "campaign_in_app_open_count")
      ?.value;
    const openRate = used.find((f) =>
      f.id === "campaign_in_app_open_rate_percent"
    )?.value;
    const couponOrders = used.find((f) =>
      f.id === "campaign_coupon_redemption_orders"
    )?.value;
    const couponDiscount = used.find((f) =>
      f.id === "campaign_coupon_discount_amount"
    )?.value;
    const deviceAttempts = used.find((f) =>
      f.id === "campaign_device_attempt_count"
    )?.value;
    const transientFailures = used.find((f) =>
      f.id === "campaign_transient_failure_attempts"
    )?.value;
    const uncertainFailures = used.find((f) =>
      f.id === "campaign_uncertain_failure_attempts"
    )?.value;
    const unregisteredFailures = used.find((f) =>
      f.id === "campaign_unregistered_device_failures"
    )?.value;
    const otherFailures = used.find((f) =>
      f.id === "campaign_other_failure_attempts"
    )?.value;
    if (
      campaignRuns === undefined || campaignRecipients === undefined ||
      pushAccepted === undefined || inAppOpens === undefined ||
      openRate === undefined
    ) {
      lines.push(
        ar
          ? "نتائج تشغيل الحملات غير مكتملة في هذه الفترة؛ لا أستنتج معدلًا أو أثرًا للمبيعات."
          : "Campaign run results are incomplete for this period; no rate or sales impact is inferred.",
      );
    } else if (campaignRuns === 0) {
      lines.push(
        ar
          ? "لا توجد تشغيلات مسجلة لحملات مستهدفة صراحةً لهذا الفرع في الفترة."
          : "No runs of campaigns explicitly targeted to this branch are recorded in this period.",
      );
    } else {
      lines.push(
        ar
          ? `نتائج الحملات المستهدفة لهذا الفرع: ${campaignRuns} تشغيلات، ${campaignRecipients} مستلمًا مسجلًا، قبول مزود Push ${pushAccepted}، و${inAppOpens} فتحًا داخل التطبيق (${
            openRate === null ? "لا توجد نسبة لغياب المستلمين" : `${openRate}%`
          }). قبول المزود لا يثبت وصول الجهاز، والفتح لا يثبت الشراء أو أثر الحملة على الإيراد.`
          : `Aggregate results for campaigns targeted to this branch: ${campaignRuns} runs, ${campaignRecipients} recorded recipients, ${pushAccepted} Push-provider acceptances, and ${inAppOpens} in-app opens (${
            openRate === null
              ? "no rate because there are no recipients"
              : `${openRate}%`
          }). Provider acceptance does not prove device delivery, and an open does not prove a purchase or campaign revenue impact.`,
      );
    }
    if (
      campaignRuns !== undefined && campaignRuns !== null && campaignRuns > 0 &&
      deviceAttempts !== undefined && deviceAttempts !== null &&
      transientFailures !== undefined && transientFailures !== null &&
      uncertainFailures !== undefined && uncertainFailures !== null &&
      unregisteredFailures !== undefined && unregisteredFailures !== null &&
      otherFailures !== undefined && otherFailures !== null
    ) {
      lines.push(
        deviceAttempts > 0
          ? ar
            ? `نتائج محاولات الأجهزة المسجلة: ${deviceAttempts} محاولة، منها ${transientFailures} رفض مؤقت، ${uncertainFailures} غير مؤكدة، ${unregisteredFailures} لجهاز غير مسجل، و${otherFailures} أخرى. هذه أعداد محاولات وليست مستلمين أو إثبات وصول؛ النتيجة غير المؤكدة لا تُعاد تلقائيًا.`
            : `Recorded device-attempt outcomes: ${deviceAttempts} attempts, including ${transientFailures} transient rejections, ${uncertainFailures} uncertain, ${unregisteredFailures} unregistered-device and ${otherFailures} other failures. These are attempts, not recipients or proof of delivery; uncertain outcomes are not retried automatically.`
          : ar
          ? "لا توجد محاولات Push مسجلة على الأجهزة لهذه التشغيلات."
          : "No Push device attempts are recorded for these runs.",
      );
    }
    if (couponOrders !== undefined && couponDiscount !== undefined) {
      lines.push(
        ar
          ? `استخدام الكوبون المرتبط بعد الإرسال: ${
            couponOrders ?? "لا توجد بيانات كافية"
          } طلبًا، وخصومات مسجلة ${
            couponDiscount ?? "غير متاحة"
          } جنيه. هذا تطابق زمني بين مستلم وكوبون فرعه خلال 30 يومًا، وليس إثباتًا لسببية الحملة أو تحصيل المبلغ.`
          : `Linked coupon use after send: ${
            couponOrders ?? "insufficient data"
          } orders and ${
            couponDiscount ?? "unavailable"
          } EGP in recorded discounts. This is a same-branch recipient/coupon time match within 30 days, not proof of campaign causation or collection.`,
      );
    }
    const repeat = used.find((f) => f.id === "customer_segment_repeat")?.value;
    const frequent = used.find((f) => f.id === "customer_segment_frequent")
      ?.value;
    if (repeat === null || frequent === null) {
      lines.push(
        ar
          ? "حجم شرائح التكرار غير متاح لأن عينة العملاء أقل من الحد الأدنى؛ لا تُنشأ قائمة مستهدفين."
          : "Repeat-visit segment sizes are unavailable because the sample is below its privacy threshold; no audience list is created.",
      );
    } else {
      lines.push(
        ar
          ? `للمراجعة فقط: ${repeat} عميلًا بزيارتين إلى أربع زيارات مكتملة و${frequent} بخمس زيارات فأكثر. هذه أحجام مجمعة وليست أهلية أو موافقة تسويقية؛ راجع ملاءمة عرض منفصل ولا تُرسل تلقائيًا.`
          : `Review only: ${repeat} customers had two to four completed visits and ${frequent} had five or more. These aggregate sizes do not establish eligibility or marketing consent; review a separate offer fit and do not send automatically.`,
      );
    }
    const offers = used.find((f) => f.id === "active_offers")?.value;
    const coupons = used.find((f) => f.id === "coupon_redemptions")?.value;
    if (offers === null || coupons === null) {
      lines.push(
        ar
          ? "لا أقترح إجراءً تسويقيًا قبل اكتمال هذه البيانات."
          : "No marketing action is suggested until these data are complete.",
      );
    } else if (offers === 0) {
      lines.push(
        ar
          ? "اقتراح للمراجعة: لا توجد عروض نشطة مسجلة حاليًا؛ راجع إعداد عرض مناسب للفرع إذا رغبت. لن يُنشأ أو يُرسل عرض تلقائيًا."
          : "Review suggestion: no active offers are currently recorded; review whether to configure a branch offer. Nothing is created or sent automatically.",
      );
    } else if (coupons === 0) {
      lines.push(
        ar
          ? "اقتراح للمراجعة: توجد عروض نشطة دون استخدام كوبونات مسجل في الفترة؛ تحقق من الأهلية والقنوات والتواريخ قبل تغيير العرض."
          : "Review suggestion: active offers exist but no coupon use is recorded in this period; check eligibility, channels and dates before changing an offer.",
      );
    } else {
      lines.push(
        ar
          ? "اقتراح للمراجعة: قارن استخدام الكوبونات بالفترة السابقة والفواتير قبل توسيع العرض؛ لا تثبت هذه الأعداد أن الحملة سببت المبيعات."
          : "Review suggestion: compare coupon use with a prior period and invoices before expanding the offer; these counts do not prove the campaign caused sales.",
      );
    }
  } else if (topic === "documents") {
    lines.push(
      ar
        ? "هذا عدّ على مستوى الشركة حتى وقت القراءة، وليس تنبيهًا قانونيًا أو إثباتًا لصلاحية المستند."
        : "This is a company-wide count at read time, not a legal alert or proof of document validity.",
    );
  } else if (topic === "recruitment") {
    lines.push(
      ar
        ? "العدد لا يتضمن بيانات المتقدمين ولا يقيّم أهليتهم."
        : "The count excludes applicant details and does not assess candidate suitability.",
    );
  } else if (topic === "service_quality") {
    lines.push(
      ar
        ? "النسبة تصف فحوص الجودة المسجلة فقط؛ ولا تقيم أداء كل موظف."
        : "The rate describes recorded quality checks only; it does not score individual employee performance.",
    );
  } else if (topic === "service_operations") {
    const delayGroups = used.find((f) => f.id === "service_delay_pattern_services")?.value ?? 0;
    const delayWorse = used.find((f) => f.id === "service_delay_worsening_services")?.value ?? 0;
    const complaintGroups = used.find((f) => f.id === "service_complaint_pattern_services")?.value ?? 0;
    const complaintWorse = used.find((f) => f.id === "service_complaint_worsening_services")?.value ?? 0;
    lines.push(
      ar
        ? `قورنت فترات متساوية باستخدام أوقات البدء الفعلية المسجلة للحجوزات: ${delayGroups} خدمة لديها عينة مناسبة و${delayWorse} خدمة ارتفعت فيها نسبة البدء المتأخر. وللشكاوى: ${complaintGroups} خدمة لديها عينة مناسبة و${complaintWorse} خدمة ارتفع فيها المعدل لكل 100 خدمة مكتملة.`
        : `Equal periods were compared using recorded physical booking start times: ${delayGroups} services met the sample minimum and ${delayWorse} had a higher late-start share. For complaints, ${complaintGroups} services met the minimum and ${complaintWorse} had a higher rate per 100 completed services.`,
    );
    lines.push(
      ar
        ? "راجع سعة الجدول وتوزيع تغطية الفريق وتدريب الخدمة عند ظهور إشارة متكررة. لا تُقرأ تفاصيل الشكوى ولا تُعرض هوية عميل أو موظف؛ لا تثبت المقارنة سببًا أو تقصيرًا فرديًا. استخدم مسار الشكوى المصرح لمراجعة الحالة عند الحاجة."
        : "When a recurring signal appears, review schedule capacity, team coverage and service refresher training. Complaint narratives and customer or employee identities are not included; the comparison proves neither cause nor individual fault. Use the authorized complaints workflow when a case needs review.",
    );
  } else if (topic === "inventory_purchases") {
    lines.push(
      ar
        ? "هذه تكلفة أوامر تم استلامها فقط؛ لا تتضمن توقع احتياج أو توصية شراء."
        : "This covers received orders only; it is not a demand forecast or purchasing recommendation.",
    );
  } else if (topic === "suspicious_activity") {
    const flagged = used.find((f) => f.id === "refund_review_events")?.value;
    const variance = used.find((f) => f.id === "till_variance_review_shifts")
      ?.value;
    const caseCount = used.find((f) => f.id === "transaction_review_case_count")?.value;
    const openCount = used.find((f) => f.id === "transaction_review_open_count")?.value;
    const highCount = used.find((f) => f.id === "transaction_review_high_open_count")?.value;
    lines.push(
      flagged && flagged > 0
        ? ar
          ? "إشارة مراجعة تجميعية: نسبة الاسترداد تجاوزت 20% مع 10 عمليات بيع و5 استردادات على الأقل. هذه إشارة لفحص السجلات يدويًا وليست حكمًا بالاحتيال ولا تحدد موظفًا أو معاملة بعينها."
          : "Aggregate review signal: the refund share exceeded 20% with at least 10 sale events and 5 refunds. Review the records manually; this is not a fraud finding and identifies no employee or individual transaction."
        : ar
        ? "لم تبلغ النسبة حد المراجعة التجميعي المحدد. هذا لا يثبت خلو العمليات من المخالفات؛ افحص السجلات عند وجود بلاغ أو دليل آخر."
        : "The aggregate review threshold was not reached. This does not prove transactions are free of issues; inspect records when other evidence warrants it.",
    );
    lines.push(
      caseCount !== null && caseCount !== undefined
        ? ar
          ? `سجل المراجعة على مستوى المعاملة يحتوي ${caseCount} إشارة محفوظة، منها ${openCount ?? 0} مفتوحة و${highCount ?? 0} عالية الخطورة. افتح لوحة المالية لمراجعة رقم المعاملة والموظف والسبب. المؤشرات لا تثبت التلاعب.`
          : `The transaction review ledger contains ${caseCount} saved signals, including ${openCount ?? 0} open and ${highCount ?? 0} high severity. Open Finance to inspect each transaction, employee and reason. Signals do not prove manipulation.`
        : ar
        ? "لا يتوفر سجل مراجعة المعاملات لهذه الفترة؛ حدّثه من لوحة المالية أولًا."
        : "Transaction review cases are unavailable for this period; refresh them from Finance first.",
    );
    lines.push(
      variance !== null && variance !== undefined && variance > 0
        ? ar
          ? "توجد فروق في إغلاقات الصندوق تتجاوز جنيهًا واحدًا؛ راجع أسبابها المسجلة ومطابقة الوردية. هذه إشارة محاسبية للمراجعة وليست دليلًا على مخالفة أو احتيال."
          : "Some sealed shifts have recorded cash differences over EGP 1; review their explanations and till reconciliation. This is an accounting review signal, not evidence of misconduct or fraud."
        : ar
        ? "لا توجد فروق إغلاق تتجاوز جنيهًا واحدًا في العينة؛ الوردية المفتوحة والفروق الأصغر مستثناة."
        : "No sealed-shift differences over EGP 1 appear in this sample; open shifts and smaller differences are excluded.",
    );
  } else if (topic === "customer_segments") {
    const lifecycleSample = used.find((f) =>
      f.id === "customer_lifecycle_sample"
    )?.value;
    const active90 = used.find((f) =>
      f.id === "customer_lifecycle_active_90d"
    )?.value;
    const atRisk = used.find((f) =>
      f.id === "customer_lifecycle_at_risk_91_180d"
    )?.value;
    const lapsed = used.find((f) =>
      f.id === "customer_lifecycle_lapsed_over_180d"
    )?.value;
    if (
      lifecycleSample === null || active90 === null || atRisk === null ||
      lapsed === null
    ) {
      lines.push(
        ar
          ? "أعداد شرائح حداثة الزيارة محجوبة عندما يقل إجمالي العينة أو أي شريحة عن 20 عميلًا؛ لا نكشف الأعداد الصغيرة."
          : "Visit-recency counts are withheld when the total sample or any segment is below 20 customers; small counts are suppressed.",
      );
    } else {
      lines.push(
        ar
          ? `في الفرع، من عينة ${lifecycleSample} عميلًا لديهم زيارة مكتملة حتى نهاية الفترة: ${active90} زاروا خلال 90 يومًا، و${atRisk} منذ 91–180 يومًا، و${lapsed} منذ أكثر من 180 يومًا.`
          : `At this branch, among ${lifecycleSample} customers with a completed visit by period end: ${active90} visited within 90 days, ${atRisk} 91–180 days ago, and ${lapsed} more than 180 days ago.`,
      );
      lines.push(
        ar
          ? "استخدم الأحجام للمراجعة فقط: لا تكشف هوية أو موافقة تسويقية، ولا تنشئ قائمة استهداف أو ترسل حملة تلقائيًا."
          : "Use these sizes for review only: they reveal neither identities nor marketing consent, and create no audience list or automatic campaign.",
      );
    }
    lines.push(
      ar
        ? "الشرائح تعدّ تكرار الحجوزات المكتملة فقط داخل الفترة. تُحجب العينة إذا كان عدد العملاء أقل من 20؛ ولا تكشف هوية العملاء أو تثبت قيمة العميل أو ولاءه المالي."
        : "Segments count completed bookings in the selected period only. Results are suppressed below 20 customers; no identities are exposed and visit frequency does not prove customer value or financial loyalty.",
    );
  } else if (topic === "inventory_recommendations") {
    lines.push(
      ar
        ? "تظهر توصيات مراجعة كمية الشراء بعد احتساب متوسط الاستهلاك خلال 28 يومًا، مهلة التوريد، أوامر المورد المؤكدة غير المستلمة، وحد الطلب الأدنى. المسودات لا تُحسب ككميات واردة، ولا ينشئ المساعد أمر شراء تلقائيًا."
        : "Review quantities use 28-day average consumption, supplier lead time, confirmed unreceived supplier orders and minimum order quantity. Drafts are not counted as incoming, and the assistant never creates a purchase order.",
    );
  } else if (topic === "staffing") {
    lines.push(
      ar
        ? "يحسب التحليل الاحتياج عند بدايات الحجوزات المتزامنة. للمواعيد المستقبلية يقارن بالورديات المخططة للفرع، وللحجوزات الحالية أو السابقة بالحضور المسجل. إسناد العامل إلى حجز مقياس منفصل. الوردية المخططة لا تثبت الحضور المستقبلي، وسجلات الحضور قد تكون ناقصة؛ راجع التنبيه قبل تعديل العمالة."
        : "At overlapping booking starts, the analysis compares service demand with owner-scheduled branch shifts for future appointments and recorded clock attendance for current or past appointments. Booking assignments remain a separate metric. Planned shifts do not prove future attendance and clock records can be incomplete; review alerts before changing staffing.",
    );
  } else if (topic === "cash_flow") {
    lines.push(
      ar
        ? "هذا صافي جزئي لحركة صندوق الوردية: الدفعات النقدية والاستردادات النقدية وحركات الصندوق المسجلة فقط. لا يشمل الحسابات البنكية أو كل المصروفات والرواتب أو يثبت السيولة الكاملة."
        : "This is a partial shift-till net: recorded cash payments/refunds and shift cash movements only. It excludes bank accounts and all non-shift expenses/payroll, so it is not total liquidity or a full cash-flow statement.",
    );
  } else if (topic === "cash_commitments") {
    lines.push(
      ar
        ? "تعرض الشرائح المؤرخة المصروفات غير المسددة ذات المواعيد المسجلة. ويظهر منفصلًا صافي الراتب في لقطات الرواتب المعتمدة والموزع على هذا الفرع بعد المدفوعات التي سجلها المالك؛ لا يوجد موعد راتب مؤكد ولا تثبت هذه القيود التحويل البنكي أو النقدي. الرواتب غير الموزعة مستبعدة، وهذا ليس إجمالي السيولة."
        : "Dated buckets show unpaid expense records with recorded due dates. A separate figure shows approved payroll snapshot amounts allocated to this branch, less owner-recorded payouts; payroll due dates are not confirmed, and these entries do not prove bank or cash transfer. Unallocated payroll is excluded. This is not total liquidity.",
    );
  } else if (topic === "comprehensive_cash_flow") {
    lines.push(
      ar
        ? "التوقع إحصائي ومحدود ببيانات الفرع: يستخدم وسيط 12 أسبوعًا مكتملًا، ولا يعد كشفًا ماليًا أو ضمانًا. الرواتب والعمولات والمشتريات ذات موعد دفع غير معروف تظهر منفصلة ولا تخصم من السيولة المتوقعة؛ التحصيل غير النقدي لا يدخل في السيولة قبل معرفة التسوية. تنبيه العجز يستدعي المراجعة ولا يثبت عجزًا فعليًا، والنتيجة الموجبة ليست فائضًا مؤكدًا."
        : "This is a limited statistical branch estimate using the median of 12 complete weeks, not a financial statement or guarantee. Payroll, commissions and purchases without payment dates remain separate and are not deducted from projected liquidity; non-cash collections are excluded until settlement timing is known. A deficit alert calls for review and does not prove a deficit, while a positive result is not a confirmed surplus.",
    );
  } else if (topic === "daily_report") {
    lines.push(
      ar
        ? "هذا تقرير وصفي ليوم واحد من السجلات المتاحة، وليس توقعًا أو توصية شراء أو تقييمًا فرديًا للموظفين. راجع البنود غير المتاحة قبل اتخاذ القرار."
        : "This is a descriptive, single-day report from available records, not a forecast, purchase recommendation or individual employee assessment. Review unavailable items before acting.",
    );
  } else if (topic === "what_if") {
    lines.push(
      ar
        ? "أدخل افتراضات تغير المبيعات ونسبة التكلفة المتغيرة في حاسبة السيناريو. الحساب يستخدم الربح والإيراد المسجلين، ويفترض ثبات بقية التكاليف ومزيج الخدمات؛ لا يتوقع المستقبل ولا يغيّر أي سجل."
        : "Enter sales-change and variable-cost assumptions in the scenario calculator. It uses recorded profit and revenue and assumes all other costs and service mix stay constant; it is not a forecast and changes no records.",
    );
  } else {lines.push(
      ar
        ? "الفوترة والتحصيل قياسان مختلفان؛ هذه الأرقام ليست الربح الفعلي."
        : "Billing and collections are different measures; these figures are not actual profit.",
    );}
  return {
    state: used.some((f) => f.value === null) ? "missing_data" : "answer",
    topic,
    answer: lines.join("\n"),
    facts: used,
    citations: used.map((f) => ({
      evidence_id: f.id,
      source: f.source,
      basis: f.basis,
      count: f.count,
    })),
    mode: "free_evidence_templates",
    paid_provider_allowed: false,
    limitations: topic === "forecast"
      ? limitations.filter((item) => item !== "no_forecast_or_causal_inference")
      : limitations,
    requires_owner_review: true,
    execution_supported: false,
  };
}
