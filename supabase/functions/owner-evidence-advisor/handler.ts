import {
  answerEvidence,
  factsFrom,
  supportedQuestions,
} from "./free_assistant.ts";
import { previousCompleteWeeks, robustFourWeekEstimate } from "./statistics.ts";
/** Owner-authorized evidence only; paid provider paths are prohibited. */
type Env = (key: string) => string | undefined;
export const actions = {
  reconcile_invoices: {
    evidence: ["billed_revenue", "cash_net"],
    ar:
      "راجع مطابقة الفواتير مع سجلات التحصيل؛ الفوترة والتحصيل قياسان مختلفان.",
    en:
      "Review invoice and collection reconciliation; billing and collections are different measures.",
  },
  review_expense_records: {
    evidence: ["recorded_expenses"],
    ar: "راجع تصنيف المصروفات واكتمال مستنداتها قبل أي قرار مالي.",
    en:
      "Review expense categorization and supporting records before financial decisions.",
  },
  verify_stock_counts: {
    evidence: ["active_products", "out_of_stock_products"],
    ar: "تحقق من الجرد الفعلي وحدود إعادة الطلب قبل تغيير المشتريات.",
    en:
      "Verify physical stock counts and reorder requirements before changing purchases.",
  },
  review_appointment_workload: {
    evidence: ["bookings", "completed_bookings"],
    ar:
      "راجع المواعيد والقدرة التشغيلية؛ عدد الحجوزات وحده لا يقيس إنتاجية الموظفين.",
    en:
      "Review appointments and operating capacity; booking counts alone do not measure employee productivity.",
  },
  review_feedback_coverage: {
    evidence: ["average_review_stars"],
    ar: "راجع مدى تمثيل المراجعات وشجّع جمع ملاحظات أوسع قبل استخلاص نتائج.",
    en:
      "Review how representative the feedback is and seek broader feedback before drawing conclusions.",
  },
} as const;

async function boundedJson(
  message: Request | Response,
  limit: number,
  timeoutMs = 0,
): Promise<unknown> {
  const reader = message.body?.getReader();
  if (!reader) throw Error("Empty body");
  const deadline = timeoutMs > 0 ? AbortSignal.timeout(timeoutMs) : undefined;
  const abort = () => {
    void reader.cancel("Body read deadline exceeded");
  };
  deadline?.addEventListener("abort", abort, { once: true });
  try {
    const chunks: Uint8Array[] = [];
    let size = 0;
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > limit) {
        await reader.cancel();
        throw Error("Body too large");
      }
      chunks.push(value);
    }
    if (deadline?.aborted) throw Error("Body read deadline exceeded");
    const bytes = new Uint8Array(size);
    let offset = 0;
    for (const chunk of chunks) {
      bytes.set(chunk, offset);
      offset += chunk.byteLength;
    }
    return JSON.parse(new TextDecoder().decode(bytes));
  } finally {
    deadline?.removeEventListener("abort", abort);
  }
}
function object(value: unknown): Record<string, unknown> {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw Error("Object required");
  }
  return value as Record<string, unknown>;
}

export function handler(env: Env, fetcher: typeof fetch = fetch) {
  return async (request: Request): Promise<Response> => {
    const origin = request.headers.get("Origin");
    // The QA build is served locally on this exact loopback origin. Keep the
    // fallback narrow so a missing env var never silently becomes wildcard
    // CORS or blocks the intended local browser QA path. A configured list
    // replaces the fallback; it is still parsed as exact origin values.
    const configuredOrigins = env("OWNER_EVIDENCE_AI_APP_ORIGIN") ??
      env("APP_ORIGIN");
    const configuredAllowlist = (configuredOrigins ??
      "http://127.0.0.1:8769,http://localhost:8769," +
        "http://127.0.0.1:8790,http://localhost:8790").split(",").map(
        (x) => x.trim(),
      ).filter(Boolean);
    // The current isolated QA owner build is served from this exact loopback
    // origin. Keep this single local origin available even when APP_ORIGIN is
    // configured for the hosted client. Authentication still requires a valid
    // owner JWT in this handler and verify_jwt remains enabled at the gateway.
    const allowed = new Set([
      ...configuredAllowlist,
      "http://127.0.0.1:8777",
      "http://localhost:8777",
    ]);
    const headers: Record<string, string> = {
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
    };
    const reply = (status: number, body: unknown) =>
      new Response(JSON.stringify(body), { status, headers });
    if (origin && !allowed.has(origin)) {
      return reply(403, { code: "origin_denied" });
    }
    if (origin) {
      headers["Access-Control-Allow-Origin"] = origin;
      headers.Vary = "Origin";
    }
    if (request.method === "OPTIONS") {
      return new Response(null, {
        status: 204,
        headers: {
          ...headers,
          "Access-Control-Allow-Methods": "POST, OPTIONS",
          "Access-Control-Allow-Headers":
            "authorization, apikey, content-type, x-client-info",
        },
      });
    }
    if (request.method !== "POST") return reply(405, { code: "post_required" });
    const auth = request.headers.get("Authorization");
    if (!auth?.match(/^Bearer \S+$/)) {
      return reply(401, { code: "authentication_required" });
    }
    let body: Record<string, unknown>;
    try {
      body = object(await boundedJson(request, 2048, 2000));
      if (
        !["status", "advise", "ask"].includes(String(body.action)) ||
        !["ar", "en"].includes(String(body.language)) ||
        typeof body.branch_id !== "string" ||
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i
          .test(body.branch_id) ||
        !/^\d{4}-\d{2}-\d{2}$/.test(String(body.from)) ||
        !/^\d{4}-\d{2}-\d{2}$/.test(String(body.to)) ||
        Object.keys(body).some((k) =>
          ![
            "action",
            "language",
            "from",
            "to",
            "branch_id",
            "consent",
            "question",
          ].includes(
            k,
          )
        ) ||
        (body.action === "ask"
          ? typeof body.question !== "string" ||
            body.question.trim().length === 0 || body.question.length > 500
          : body.question !== undefined)
      ) throw Error("Invalid request");
      if (
        body.action === "ask" && body.question === "daily_report" &&
        body.from !== body.to
      ) return reply(400, { code: "daily_report_requires_one_day" });
    } catch {
      return reply(400, { code: "invalid_request" });
    }
    const base = env("SUPABASE_URL");
    const anon = env("SUPABASE_ANON_KEY");
    if (!base || !anon) return reply(503, { code: "unavailable" });
    const signal = AbortSignal.timeout(25000);
    const h = {
      apikey: anon,
      Authorization: auth,
      "Content-Type": "application/json",
    };
    try {
      const user = await fetcher(`${base}/auth/v1/user`, {
        headers: h,
        signal,
      });
      if (!user.ok) return reply(401, { code: "authentication_required" });
      // The existing RPC checks the current database role, not JWT user_metadata.
      const response = await fetcher(
        `${base}/rest/v1/rpc/get_owner_business_insights_for_branch`,
        {
          method: "POST",
          headers: h,
          signal,
          body: JSON.stringify({
            p_branch: body.branch_id,
            p_from: body.from,
            p_to: body.to,
          }),
        },
      );
      if (!response.ok) {
        return reply(
          response.status === 403 || response.status === 401 ? 403 : 503,
          { code: "owner_evidence_unavailable" },
        );
      }
      const evidence = object(await boundedJson(response, 32768));
      if (
        evidence.branch_id !== body.branch_id ||
        evidence.scope !== "selected_active_branch"
      ) {
        return reply(503, { code: "owner_evidence_scope_mismatch" });
      }
      factsFrom(evidence);
      if (
        body.action === "ask" &&
        (body.question === "profit" || body.question === "summary" ||
          body.question === "daily_report" || body.question === "what_if")
      ) {
        const profitResponse = await fetcher(
          `${base}/rest/v1/rpc/get_owner_finance_profit_assessment`,
          {
            method: "POST",
            headers: h,
            signal,
            body: JSON.stringify({
              p_branch: body.branch_id,
              p_from: body.from,
              p_to: body.to,
            }),
          },
        );
        if (!profitResponse.ok) {
          return reply(
            profitResponse.status === 401 || profitResponse.status === 403
              ? 403
              : 503,
            { code: "owner_profit_evidence_unavailable" },
          );
        }
        const profit = object(await boundedJson(profitResponse, 16384));
        if (
          profit.branch_id !== body.branch_id ||
          profit.from !== body.from || profit.to !== body.to ||
          profit.currency !== "EGP" || typeof profit.confirmed !== "boolean" ||
          (profit.confirmed
            ? typeof profit.net_profit !== "number" ||
              !Number.isFinite(profit.net_profit)
            : profit.net_profit !== null) ||
          !(profit.revenue_ex_vat === null ||
            typeof profit.revenue_ex_vat === "number" &&
              Number.isFinite(profit.revenue_ex_vat) &&
              profit.revenue_ex_vat >= 0)
        ) {
          return reply(503, { code: "owner_profit_evidence_invalid" });
        }
        const priorFacts = factsFrom(evidence);
        const billed = priorFacts.find((fact) => fact.id === "billed_revenue");
        evidence.metrics = [
          ...(evidence.metrics as unknown[]),
          {
            code: "confirmed_net_profit",
            value: profit.confirmed ? profit.net_profit : null,
            unit: "EGP",
            source: "get_owner_finance_profit_assessment",
            count: billed?.count ?? 0,
            basis: "window",
          },
          ...(body.question === "what_if"
            ? [{
              code: "confirmed_profit_basis_revenue",
              value: profit.confirmed ? profit.revenue_ex_vat : null,
              unit: "EGP",
              source: "get_owner_finance_profit_assessment",
              count: billed?.count ?? 0,
              basis: "window",
            }]
            : []),
        ];
      }
      if (body.action === "ask" && body.question === "forecast") {
        const weeks = previousCompleteWeeks(String(body.to));
        const series: Array<
          {
            revenue: number | null;
            cash: number | null;
            till: number | null;
            invoices: number;
            payments: number;
            tillRecords: number;
          }
        > = [];
        for (let offset = 0; offset < weeks.length; offset += 3) {
          const group = weeks.slice(offset, offset + 3);
          const rows = await Promise.all(group.map(async (week) => {
            const [weeklyResponse, tillResponse] = await Promise.all([
              fetcher(
                `${base}/rest/v1/rpc/get_owner_business_insights_for_branch`,
                {
                  method: "POST",
                  headers: h,
                  signal,
                  body: JSON.stringify({
                    p_branch: body.branch_id,
                    p_from: week.from,
                    p_to: week.to,
                  }),
                },
              ),
              fetcher(
                `${base}/rest/v1/rpc/get_owner_operational_assistant_analytics`,
                {
                  method: "POST",
                  headers: h,
                  signal,
                  body: JSON.stringify({
                    p_branch: body.branch_id,
                    p_from: week.from,
                    p_to: week.to,
                  }),
                },
              ),
            ]);
            if (!weeklyResponse.ok || !tillResponse.ok) {
              throw Error("Weekly owner evidence unavailable");
            }
            const weekly = object(await boundedJson(weeklyResponse, 32768));
            const tillData = object(await boundedJson(tillResponse, 16384));
            if (
              weekly.branch_id !== body.branch_id ||
              weekly.scope !== "selected_active_branch" ||
              tillData.branch_id !== body.branch_id ||
              tillData.scope !== "selected_active_branch" ||
              tillData.from !== week.from || tillData.to !== week.to ||
              tillData.currency !== "EGP"
            ) {
              throw Error("Weekly owner evidence scope mismatch");
            }
            const metrics = factsFrom(weekly);
            const tillMetrics = factsFrom(tillData);
            return {
              revenue: metrics.find((fact) =>
                fact.id === "billed_revenue"
              )?.value ?? null,
              invoices: metrics.find((fact) =>
                fact.id === "billed_revenue"
              )?.count ?? 0,
              cash: metrics.find((fact) => fact.id === "cash_net")?.value ??
                null,
              payments: metrics.find((fact) => fact.id === "cash_net")?.count ??
                0,
              till: tillMetrics.find((fact) =>
                fact.id === "till_partial_net_flow"
              )?.value ?? null,
              tillRecords: tillMetrics.find((fact) =>
                fact.id === "till_partial_net_flow"
              )?.count ?? 0,
            };
          }));
          series.push(...rows);
        }
        const revenue = robustFourWeekEstimate(
          series.map((week) => ({ value: week.revenue, count: week.invoices })),
        );
        const cash = robustFourWeekEstimate(
          series.map((week) => ({ value: week.cash, count: week.payments })),
        );
        const till = robustFourWeekEstimate(
          series.map((week) => ({ value: week.till, count: week.tillRecords })),
        );
        const profitResponse = await fetcher(
          `${base}/rest/v1/rpc/get_owner_finance_profit_assessment`,
          {
            method: "POST",
            headers: h,
            signal,
            body: JSON.stringify({
              p_branch: body.branch_id,
              p_from: weeks[0].from,
              p_to: weeks.at(-1)!.to,
            }),
          },
        );
        if (!profitResponse.ok) {
          return reply(503, { code: "owner_profit_evidence_unavailable" });
        }
        const profit = object(await boundedJson(profitResponse, 16384));
        if (
          profit.branch_id !== body.branch_id ||
          profit.from !== weeks[0].from ||
          profit.to !== weeks.at(-1)!.to || profit.currency !== "EGP" ||
          typeof profit.confirmed !== "boolean" ||
          (profit.confirmed
            ? typeof profit.net_profit !== "number" ||
              !Number.isFinite(profit.net_profit)
            : profit.net_profit !== null)
        ) return reply(503, { code: "owner_profit_evidence_invalid" });
        const profitRunRate = profit.confirmed
          ? Number(profit.net_profit) / 12 * 4
          : null;
        evidence.metrics = [
          {
            code: "revenue_forecast_next_4w",
            value: revenue.value === null ? null : Math.max(0, revenue.value),
            unit: "EGP",
            source: "owner_evidence_theil_sen_weekly_series",
            count: revenue.sourceRows,
            basis: "projection_next_4_weeks",
          },
          {
            code: "revenue_trend_deviation_12w",
            value: revenue.medianTrendDeviation,
            unit: "EGP",
            source: "owner_evidence_theil_sen_weekly_series",
            count: revenue.sourceRows,
            basis: "historical_trend_deviation_not_interval",
          },
          {
            code: "cash_collections_projection_next_4w",
            value: cash.value,
            unit: "EGP",
            source: "owner_evidence_theil_sen_weekly_series",
            count: cash.sourceRows,
            basis: "projection_next_4_weeks",
          },
          {
            code: "cash_trend_deviation_12w",
            value: cash.medianTrendDeviation,
            unit: "EGP",
            source: "owner_evidence_theil_sen_weekly_series",
            count: cash.sourceRows,
            basis: "historical_trend_deviation_not_interval",
          },
          {
            code: "till_cash_flow_projection_next_4w",
            value: till.value,
            unit: "EGP",
            source: "owner_evidence_theil_sen_till_flow_series",
            count: till.sourceRows,
            basis: "projection_next_4_weeks",
          },
          {
            code: "till_trend_deviation_12w",
            value: till.medianTrendDeviation,
            unit: "EGP",
            source: "owner_evidence_theil_sen_till_flow_series",
            count: till.sourceRows,
            basis: "historical_trend_deviation_not_interval",
          },
          {
            code: "confirmed_profit_run_rate_next_4w",
            value: profitRunRate,
            unit: "EGP",
            source: "get_owner_finance_profit_assessment",
            count: 12,
            basis: "projection_next_4_weeks",
          },
        ];
      }
      let operationalLimitations: string[] = [];
      let inventoryReviewLines: string[] | null = null;
      let staffingReviewLines: string[] | null = null;
      let serviceOperationsLines: string[] | null = null;
      let fleetReceivableReviewLines: string[] | null = null;
      let commitmentLimitations: string[] = [];
      let cashFlowLimitations: string[] = [];
      const supplementLimitations: string[] = [];
      if (body.action === "ask" && body.question === "service_operations") {
        const operationsResponse = await fetcher(
          `${base}/rest/v1/rpc/get_owner_service_operations_patterns`,
          {
            method: "POST",
            headers: h,
            signal,
            body: JSON.stringify({
              p_branch: body.branch_id,
              p_from: body.from,
              p_to: body.to,
            }),
          },
        );
        if (!operationsResponse.ok) {
          return reply(
            operationsResponse.status === 401 ||
              operationsResponse.status === 403
              ? 403
              : 503,
            { code: "owner_service_operations_unavailable" },
          );
        }
        const operations = object(await boundedJson(operationsResponse, 32768));
        const period = object(operations.period);
        const comparison = object(operations.comparison_period);
        const requestedFrom = Date.parse(`${body.from}T00:00:00Z`);
        const requestedTo = Date.parse(`${body.to}T00:00:00Z`);
        const previousFrom = Date.parse(`${String(comparison.from)}T00:00:00Z`);
        const previousTo = Date.parse(`${String(comparison.to)}T00:00:00Z`);
        const periodDays = (requestedTo - requestedFrom) / 86400000 + 1;
        const safeNumbers = (value: unknown, keys: string[], minimum = 0) => {
          const row = object(value);
          return keys.every((key) =>
            Number.isSafeInteger(row[key]) && Number(row[key]) >= minimum
          );
        };
        const finiteRange = (
          value: unknown,
          min: number,
          max = Number.MAX_SAFE_INTEGER,
        ) =>
          typeof value === "number" && Number.isFinite(value) && value >= min &&
          value <= max;
        const containsPersonalKey = (value: unknown): boolean => {
          if (Array.isArray(value)) return value.some(containsPersonalKey);
          if (!value || typeof value !== "object") return false;
          return Object.entries(value as Record<string, unknown>).some((
            [key, nested],
          ) =>
            /(employee|staff|worker|actor|customer|phone|user|email|details|note|attachment)/i
              .test(key) || containsPersonalKey(nested)
          );
        };
        if (
          operations.branch_id !== body.branch_id ||
          operations.scope !== "selected_active_branch" ||
          period.from !== body.from || period.to !== body.to ||
          operations.minimum_sample !== 5 ||
          !Number.isFinite(requestedFrom) || !Number.isFinite(requestedTo) ||
          periodDays < 1 || periodDays > 184 ||
          previousTo + 86400000 !== requestedFrom ||
          requestedFrom - previousFrom !== periodDays * 86400000 ||
          !Array.isArray(operations.services) ||
          operations.services.length > 100 ||
          !Array.isArray(operations.recommendations) ||
          operations.recommendations.length > 200 ||
          !Array.isArray(operations.limitations) ||
          !(operations.unattributed_complaints === null ||
            Number.isSafeInteger(operations.unattributed_complaints) &&
              Number(operations.unattributed_complaints) >= 5) ||
          containsPersonalKey(operations)
        ) return reply(503, { code: "owner_service_operations_scope_invalid" });

        const services = operations.services.map((raw) => {
          const service = object(raw);
          if (
            typeof service.service_item_id !== "string" ||
            !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i
              .test(service.service_item_id) ||
            typeof service.name_ar !== "string" ||
            service.name_ar.trim().length === 0 ||
            service.name_ar.length > 120 ||
            typeof service.name_en !== "string" ||
            service.name_en.trim().length === 0 || service.name_en.length > 120
          ) throw Error("Invalid service operations row");
          let delay: Record<string, unknown> | null = null;
          if (service.delay !== null) {
            const value = object(service.delay);
            if (
              !safeNumbers(value, ["previous_samples", "current_samples"], 5) ||
              !safeNumbers(value, [
                "previous_late_starts",
                "current_late_starts",
              ]) ||
              Number(value.previous_late_starts) >
                Number(value.previous_samples) ||
              Number(value.current_late_starts) >
                Number(value.current_samples) ||
              !finiteRange(value.previous_late_rate_percent, 0, 100) ||
              !finiteRange(value.current_late_rate_percent, 0, 100) ||
              !finiteRange(value.previous_median_delay_minutes, 0) ||
              !finiteRange(value.current_median_delay_minutes, 0) ||
              !finiteRange(value.median_delay_change_minutes, -1000000)
            ) throw Error("Invalid delay evidence");
            delay = value;
          }
          let complaints: Record<string, unknown> | null = null;
          if (service.complaints !== null) {
            const value = object(service.complaints);
            if (
              !safeNumbers(value, [
                "previous_completed_services",
                "current_completed_services",
              ], 5) ||
              !safeNumbers(value, ["previous_count", "current_count"]) ||
              !finiteRange(value.previous_per_100_completed, 0) ||
              !finiteRange(value.current_per_100_completed, 0) ||
              !finiteRange(value.change_per_100_completed, -1000000)
            ) throw Error("Invalid complaint evidence");
            complaints = value;
          }
          if (delay === null && complaints === null) {
            throw Error("Empty service pattern");
          }
          return {
            ...service,
            service_item_id: service.service_item_id,
            delay,
            complaints,
          };
        });
        const serviceIds = new Set(
          services.map((service) => String(service.service_item_id)),
        );
        const recommendations = operations.recommendations.map((raw) => {
          const item = object(raw);
          const evidence = object(item.evidence);
          if (
            !serviceIds.has(String(item.service_item_id)) ||
            ![
              "review_service_scheduling_and_team_coverage",
              "review_service_handling_and_team_training",
            ].includes(String(item.code)) ||
            typeof item.name_ar !== "string" || item.name_ar.length > 120 ||
            typeof item.name_en !== "string" || item.name_en.length > 120 ||
            typeof item.ar !== "string" || item.ar.length > 500 ||
            typeof item.en !== "string" || item.en.length > 500 ||
            Object.keys(evidence).length > 4
          ) throw Error("Invalid service operations recommendation");
          return item;
        });
        const delayServices = services.filter((item) => item.delay !== null);
        const complaintServices = services.filter((item) =>
          item.complaints !== null
        );
        const delayWorsening = recommendations.filter((item) =>
          item.code === "review_service_scheduling_and_team_coverage"
        );
        const complaintWorsening = recommendations.filter((item) =>
          item.code === "review_service_handling_and_team_training"
        );
        const fact = (code: string, value: number, count: number) => ({
          code,
          value,
          unit: "count",
          source: "get_owner_service_operations_patterns",
          count,
          basis: "equal_period_minimum_5",
        });
        evidence.metrics = [
          ...(Array.isArray(evidence.metrics) ? evidence.metrics : []),
          fact(
            "service_delay_pattern_services",
            delayServices.length,
            delayServices.length,
          ),
          fact(
            "service_delay_worsening_services",
            delayWorsening.length,
            delayServices.length,
          ),
          fact(
            "service_complaint_pattern_services",
            complaintServices.length,
            complaintServices.length,
          ),
          fact(
            "service_complaint_worsening_services",
            complaintWorsening.length,
            complaintServices.length,
          ),
        ];
        const ar = String(body.language) === "ar";
        serviceOperationsLines = [
          ar
            ? `مقارنة وصفية بين فترتين متساويتين: ${delayServices.length} خدمة اجتازت حد العينة لمواعيد البدء الفعلية، و${delayWorsening.length} أظهرت نسبة تأخر أعلى. ${complaintServices.length} خدمة اجتازت حد العينة للشكاوى، و${complaintWorsening.length} أظهرت معدل شكاوى أعلى لكل 100 خدمة مكتملة.`
            : `Descriptive comparison of equal periods: ${delayServices.length} services met the actual-start sample minimum and ${delayWorsening.length} had a higher late-start share. ${complaintServices.length} services met the complaint sample minimum and ${complaintWorsening.length} had a higher complaint rate per 100 completed services.`,
          ...recommendations.slice(0, 8).map((item) => {
            const service = ar ? item.name_ar : item.name_en;
            const delay =
              item.code === "review_service_scheduling_and_team_coverage";
            return ar
              ? `• ${service}: ${
                delay
                  ? "راجع تداخل المواعيد وتغطية الفريق أو هامش بدء الخدمة"
                  : "راجع مسار استقبال الشكاوى وتدريب الفريق على الخدمة"
              }. الإشارة وصفية ولا تحدد سببًا أو موظفًا بعينه.`
              : `• ${service}: ${
                delay
                  ? "review appointment overlap, team coverage or the service start buffer"
                  : "review complaint handling and team refresher training"
              }. This signal does not identify a cause or individual employee.`;
          }),
          ...(services.length === 0
            ? [
              ar
                ? "لم تتوفر خمس مشاهدات في كل فترة للمقارنة؛ لا توجد نتيجة تشغيلية مستنتجة."
                : "Fewer than five comparable observations were available in each period; no operational conclusion is inferred.",
            ]
            : []),
          ...(Number.isSafeInteger(operations.unattributed_complaints)
            ? [
              ar
                ? `شكاوى غير مرتبطة بخدمة محددة: ${operations.unattributed_complaints}; لم تُقرأ تفاصيلها.`
                : `Complaints not attributable to a specific service: ${operations.unattributed_complaints}; their details were not read.`,
            ]
            : []),
        ];
        operationalLimitations.push(...(operations.limitations as string[]));
      }
      const operationalTopics = new Set([
        "suspicious_activity",
        "customer_segments",
        "inventory_recommendations",
        "staffing",
        "cash_flow",
      ]);
      const operationalEvidenceTopics = new Set([
        ...operationalTopics,
        "loyalty_marketing",
      ]);
      if (
        body.action === "ask" &&
        operationalEvidenceTopics.has(String(body.question))
      ) {
        const analyticsResponse = await fetcher(
          `${base}/rest/v1/rpc/get_owner_operational_assistant_analytics`,
          {
            method: "POST",
            headers: h,
            signal,
            body: JSON.stringify({
              p_branch: body.branch_id,
              p_from: body.from,
              p_to: body.to,
            }),
          },
        );
        if (!analyticsResponse.ok) {
          return reply(
            analyticsResponse.status === 401 || analyticsResponse.status === 403
              ? 403
              : 503,
            { code: "owner_operational_analytics_unavailable" },
          );
        }
        const analytics = object(await boundedJson(analyticsResponse, 16384));
        if (
          analytics.branch_id !== body.branch_id ||
          analytics.scope !== "selected_active_branch" ||
          analytics.from !== body.from || analytics.to !== body.to ||
          analytics.currency !== "EGP"
        ) {
          return reply(503, {
            code: "owner_operational_analytics_scope_mismatch",
          });
        }
        const metrics = factsFrom(analytics);
        if (metrics.length !== 19 || !Array.isArray(analytics.limitations)) {
          return reply(503, { code: "owner_operational_analytics_invalid" });
        }
        if (
          ["cash_flow", "suspicious_activity"].includes(String(body.question))
        ) {
          if (analytics.fleet_receivables === undefined) {
            supplementLimitations.push("fleet_receivable_summary_unavailable");
          } else {
            const fleet = object(analytics.fleet_receivables);
            const money = (value: unknown) =>
              typeof value === "number" && Number.isFinite(value) && value >= 0;
            const count = (value: unknown) =>
              Number.isSafeInteger(value) && Number(value) >= 0;
            if (
              fleet.branch_id !== body.branch_id || fleet.from !== body.from ||
              fleet.to !== body.to || fleet.is_profit !== false ||
              fleet.is_cash_collected !== false ||
              fleet.pending_transfers_are_unverified !== true ||
              !money(fleet.open_contract_receivables_egp) ||
              !money(fleet.overdue_contract_receivables_egp) ||
              !count(fleet.overdue_invoice_count) ||
              !count(fleet.pending_transfer_review_count) ||
              !money(fleet.pending_transfer_amount_egp) ||
              (fleet.credit_limit_utilization_percent !== null &&
                (typeof fleet.credit_limit_utilization_percent !== "number" ||
                  !Number.isFinite(fleet.credit_limit_utilization_percent) ||
                  fleet.credit_limit_utilization_percent < 0 ||
                  fleet.credit_limit_utilization_percent > 100))
            ) {
              return reply(503, {
                code: "owner_fleet_receivable_summary_invalid",
              });
            }
            const ar = String(body.language) === "ar";
            const fmt = (value: unknown) =>
              new Intl.NumberFormat(
                ar ? "ar-EG" : "en-GB",
                { maximumFractionDigits: 2 },
              ).format(Number(value));
            fleetReceivableReviewLines = [
              ar
                ? `ذمم عقود الشركات المفتوحة ${
                  fmt(fleet.open_contract_receivables_egp)
                } جنيه، منها ${
                  fmt(fleet.overdue_contract_receivables_egp)
                } جنيه متأخرة على ${fleet.overdue_invoice_count} فاتورة. هذه ذمم مدينة وليست إيرادًا أو نقدًا محصلًا.`
                : `Open company-contract receivables are ${
                  fmt(fleet.open_contract_receivables_egp)
                } EGP, including ${
                  fmt(fleet.overdue_contract_receivables_egp)
                } EGP overdue across ${fleet.overdue_invoice_count} invoices. These are receivables, not revenue or collected cash.`,
              ar
                ? `إثباتات تحويل بنكي بانتظار مراجعة مستقلة: ${fleet.pending_transfer_review_count} بإجمالي ${
                  fmt(fleet.pending_transfer_amount_egp)
                } جنيه؛ لم تُسجل مدفوعة قبل الاعتماد.`
                : `Bank-transfer proofs awaiting independent review: ${fleet.pending_transfer_review_count}, totaling ${
                  fmt(fleet.pending_transfer_amount_egp)
                } EGP; none is recorded as paid before approval.`,
              ...(fleet.credit_limit_utilization_percent === null ? [] : [
                ar
                  ? `استخدام حدود الائتمان المسجل: ${
                    fmt(fleet.credit_limit_utilization_percent)
                  }٪.`
                  : `Recorded credit-limit utilization: ${
                    fmt(fleet.credit_limit_utilization_percent)
                  }%.`,
              ]),
            ];
          }
        }
        if (String(body.question) === "staffing") {
          const staffingResponse = await fetcher(
            `${base}/rest/v1/rpc/get_owner_staffing_demand_recommendations`,
            {
              method: "POST",
              headers: h,
              signal,
              body: JSON.stringify({
                p_branch: body.branch_id,
                p_from: body.from,
                p_to: body.to,
              }),
            },
          );
          if (!staffingResponse.ok) {
            return reply(
              staffingResponse.status === 401 || staffingResponse.status === 403
                ? 403
                : 503,
              { code: "owner_staffing_recommendations_unavailable" },
            );
          }
          const staffing = object(await boundedJson(staffingResponse, 16384));
          if (
            staffing.branch_id !== body.branch_id ||
            staffing.scope !== "selected_active_branch" ||
            staffing.from !== body.from || staffing.to !== body.to ||
            typeof staffing.timezone !== "string" ||
            !Number.isSafeInteger(staffing.booking_count) ||
            !Number.isSafeInteger(staffing.peak_required_workers) ||
            !Number.isSafeInteger(staffing.peak_assigned_workers) ||
            !Number.isSafeInteger(staffing.peak_available_workers) ||
            !Number.isSafeInteger(staffing.peak_scheduled_workers) ||
            !Number.isSafeInteger(staffing.peak_attendance_workers) ||
            !Number.isSafeInteger(staffing.shortage_windows) ||
            !Number.isSafeInteger(staffing.surplus_windows) ||
            !Array.isArray(staffing.review_windows) ||
            !Array.isArray(staffing.limitations)
          ) {
            return reply(503, {
              code: "owner_staffing_recommendations_invalid",
            });
          }
          const reviewWindows = staffing.review_windows.slice(0, 24).map(
            (raw) => {
              const window = object(raw);
              if (
                typeof window.at !== "string" ||
                !["scheduled_roster", "clocked_attendance"].includes(
                  String(window.coverage_basis),
                ) ||
                !Number.isSafeInteger(window.required_workers) ||
                !Number.isSafeInteger(window.assigned_workers) ||
                !Number.isSafeInteger(window.available_workers) ||
                !Number.isSafeInteger(window.scheduled_workers) ||
                !Number.isSafeInteger(window.attendance_workers) ||
                !Number.isSafeInteger(window.gap) ||
                Number(window.gap) !== Number(window.required_workers) -
                    Number(window.available_workers)
              ) throw Error("Invalid staffing window");
              return window;
            },
          );
          staffingReviewLines = [
            String(body.language) === "ar"
              ? `تحليل الحجز المتزامن: ${staffing.booking_count} حجزًا؛ ذروة الاحتياج ${staffing.peak_required_workers} عامل، والتغطية المتاحة ${staffing.peak_available_workers} (وردية مستقبلية ${staffing.peak_scheduled_workers}؛ حضور مسجل ${staffing.peak_attendance_workers}). العمال المسندون للحجوزات ${staffing.peak_assigned_workers} مقياس منفصل.`
              : `Concurrent booking analysis: ${staffing.booking_count} bookings; peak demand ${staffing.peak_required_workers}, coverage ${staffing.peak_available_workers} (future scheduled ${staffing.peak_scheduled_workers}; recorded attendance ${staffing.peak_attendance_workers}); ${staffing.peak_assigned_workers} booking-assigned workers are reported separately.`,
            ...(Number(staffing.shortage_windows) > 0
              ? [
                String(body.language) === "ar"
                  ? `تنبيه: توجد ${staffing.shortage_windows} نقطة بداية حجز بتغطية مجدولة أو حضور مسجل أقل من الاحتياج.`
                  : `Alert: ${staffing.shortage_windows} booking-start points have fewer scheduled workers or recorded attendees than configured service demand.`,
              ]
              : [
                String(body.language) === "ar"
                  ? "لا يظهر نقص في التغطية المجدولة أو الحضور المسجل عند نقاط بداية الحجوزات ضمن الفترة."
                  : "No scheduled-roster or recorded-attendance shortage appears at booking start points in this period.",
              ]),
            ...(Number(staffing.surplus_windows) > 0
              ? [
                String(body.language) === "ar"
                  ? `إشارة مراجعة: ${staffing.surplus_windows} نقطة لديها تغطية مجدولة أو حضور مسجل أعلى من الاحتياج؛ راجعها قبل تغيير الجدول.`
                  : `Review signal: ${staffing.surplus_windows} points have scheduled or recorded coverage above demand; review before changing the roster.`,
              ]
              : []),
            ...reviewWindows.slice(0, 6).map((window) =>
              String(body.language) === "ar"
                ? `• ${window.at}: المطلوب ${window.required_workers}، المتاح ${window.available_workers} (${
                  window.coverage_basis === "scheduled_roster"
                    ? "مجدول"
                    : "حضور مسجل"
                })، المسند للحجوزات ${window.assigned_workers}، الفارق ${window.gap}.`
                : `• ${window.at}: ${window.required_workers} required, ${window.available_workers} ${
                  window.coverage_basis === "scheduled_roster"
                    ? "scheduled"
                    : "clocked in"
                }, ${window.assigned_workers} booking-assigned, gap ${window.gap}.`
            ),
          ];
          supplementLimitations.push(...(staffing.limitations as string[]));
        }
        const selectedOperationalMetrics = operationalTopics.has(
            String(body.question),
          )
          ? (analytics.metrics as unknown[]).slice(0, 19)
          : (analytics.metrics as Record<string, unknown>[]).filter((metric) =>
            metric.code === "customer_segment_repeat" ||
            metric.code === "customer_segment_frequent" ||
            String(metric.code).startsWith("customer_lifecycle_")
          );
        if (
          String(body.question) === "loyalty_marketing" &&
          selectedOperationalMetrics.length !== 6
        ) {
          return reply(503, { code: "owner_marketing_segment_data_invalid" });
        }
        if (String(body.question) === "loyalty_marketing") {
          const campaignResponse = await fetcher(
            `${base}/rest/v1/rpc/get_owner_campaign_performance_for_branch`,
            {
              method: "POST",
              headers: h,
              signal,
              body: JSON.stringify({
                p_branch: body.branch_id,
                p_from: body.from,
                p_to: body.to,
              }),
            },
          );
          if (!campaignResponse.ok) {
            return reply(
              campaignResponse.status === 401 ||
                campaignResponse.status === 403
                ? 403
                : 503,
              { code: "owner_campaign_performance_unavailable" },
            );
          }
          const campaign = object(
            await boundedJson(campaignResponse, 16384),
          );
          if (
            campaign.branch_id !== body.branch_id ||
            campaign.scope !== "selected_active_branch" ||
            campaign.campaign_scope !== "explicit_branch_target_only" ||
            campaign.conversion_attribution_available !== false ||
            typeof campaign.coupon_redemption_attribution_available !==
              "boolean" ||
            campaign.sale_revenue_attribution_available !== false ||
            typeof campaign.attribution_caveat !== "string" ||
            object(campaign.period).from !== body.from ||
            object(campaign.period).to !== body.to ||
            !Array.isArray(campaign.metrics)
          ) {
            return reply(503, {
              code: "owner_campaign_performance_scope_invalid",
            });
          }
          let campaignFacts: ReturnType<typeof factsFrom>;
          try {
            campaignFacts = factsFrom({ metrics: campaign.metrics });
          } catch {
            return reply(503, {
              code: "owner_campaign_performance_metrics_invalid",
            });
          }
          const campaignIds = campaignFacts.map((fact) => fact.id).sort();
          const expectedCampaignIds = [
            "campaign_in_app_open_count",
            "campaign_in_app_open_rate_percent",
            "campaign_coupon_redemption_orders",
            "campaign_coupon_discount_amount",
            "campaign_device_attempt_count",
            "campaign_transient_failure_attempts",
            "campaign_uncertain_failure_attempts",
            "campaign_unregistered_device_failures",
            "campaign_other_failure_attempts",
            "campaign_push_accepted_count",
            "campaign_recipient_count",
            "campaign_run_count",
          ].sort();
          if (
            campaignFacts.length !== expectedCampaignIds.length ||
            campaignIds.some((id, index) => id !== expectedCampaignIds[index])
          ) {
            return reply(503, {
              code: "owner_campaign_performance_metrics_invalid",
            });
          }
          selectedOperationalMetrics.push(...campaign.metrics);
        }
        if (String(body.question) === "inventory_recommendations") {
          const inventoryResponse = await fetcher(
            `${base}/rest/v1/rpc/get_owner_inventory_replenishment_recommendations`,
            {
              method: "POST",
              headers: h,
              signal,
              body: JSON.stringify({ p_branch: body.branch_id }),
            },
          );
          if (!inventoryResponse.ok) {
            return reply(
              inventoryResponse.status === 401 ||
                inventoryResponse.status === 403
                ? 403
                : 503,
              { code: "owner_inventory_recommendations_unavailable" },
            );
          }
          const inventory = object(
            await boundedJson(inventoryResponse, 16384),
          );
          if (
            inventory.branch_id !== body.branch_id ||
            inventory.scope !== "selected_active_branch" ||
            !/^\d{4}-\d{2}-\d{2}$/.test(String(inventory.as_of)) ||
            inventory.usage_days !== 28 || inventory.target_days !== 14 ||
            !Number.isSafeInteger(inventory.eligible_products) ||
            Number(inventory.eligible_products) < 0 ||
            !Array.isArray(inventory.recommendations) ||
            inventory.recommendations.length > 12 ||
            !Array.isArray(inventory.limitations)
          ) {
            return reply(503, {
              code: "owner_inventory_recommendations_invalid",
            });
          }
          const seenItems = new Set<string>();
          const recommendations: Array<{
            name: string;
            stock: number;
            incoming: number;
            used: number;
            target: number;
            units: number;
            leadDays: number;
            minimum: number;
          }> = [];
          for (const raw of inventory.recommendations) {
            const item = object(raw);
            const stock = item.current_stock;
            const used = item.consumed_units_28d;
            const target = item.target_stock;
            const units = item.units_to_review;
            const incoming = item.incoming_units;
            const leadDays = item.supplier_lead_time_days;
            const minimum = item.minimum_order_quantity;
            const calculatedTarget = typeof used === "number" &&
                Number.isSafeInteger(leadDays)
              ? Math.ceil(used / 28 * (Number(leadDays) + 14))
              : Number.NaN;
            const rawNeed = Number.isSafeInteger(calculatedTarget) &&
                Number.isSafeInteger(stock) && Number.isSafeInteger(incoming)
              ? Math.max(0, calculatedTarget - Number(stock) - Number(incoming))
              : Number.NaN;
            const calculatedUnits = Number.isSafeInteger(minimum) &&
                Number(minimum) > 0 && rawNeed > 0
              ? Math.ceil(rawNeed / Number(minimum)) * Number(minimum)
              : rawNeed;
            if (
              typeof item.item_id !== "string" ||
              !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i
                .test(item.item_id) ||
              seenItems.has(item.item_id) ||
              typeof item.name_ar !== "string" ||
              item.name_ar.trim().length === 0 || item.name_ar.length > 120 ||
              typeof item.name_en !== "string" ||
              item.name_en.trim().length === 0 || item.name_en.length > 120 ||
              !Number.isSafeInteger(stock) || Number(stock) < 0 ||
              typeof used !== "number" || !Number.isFinite(used) || used <= 0 ||
              !Number.isSafeInteger(incoming) || Number(incoming) < 0 ||
              !Number.isSafeInteger(leadDays) || Number(leadDays) < 0 ||
              Number(leadDays) > 365 ||
              !Number.isSafeInteger(minimum) || Number(minimum) < 1 ||
              !Number.isSafeInteger(target) ||
              Number(target) !== calculatedTarget ||
              !Number.isSafeInteger(units) || Number(units) <= 0 ||
              Number(units) !== calculatedUnits ||
              !Number.isSafeInteger(item.movement_count) ||
              Number(item.movement_count) < 5 ||
              !Number.isSafeInteger(item.active_days) ||
              Number(item.active_days) < 3
            ) {
              return reply(503, {
                code: "owner_inventory_recommendation_invalid",
              });
            }
            seenItems.add(item.item_id);
            recommendations.push({
              name: String(body.language) === "ar"
                ? item.name_ar
                : item.name_en,
              stock: Number(stock),
              incoming: Number(incoming),
              used: Number(used),
              target: Number(target),
              units: Number(units),
              leadDays: Number(leadDays),
              minimum: Number(minimum),
            });
          }
          if (Number(inventory.eligible_products) < recommendations.length) {
            return reply(503, {
              code: "owner_inventory_recommendations_invalid",
            });
          }
          inventoryReviewLines = recommendations.length > 0
            ? [
              String(body.language) === "ar"
                ? "أصناف لمراجعة إعادة التوريد (أعلى 12 حسب الكمية):"
                : "Items to review for replenishment (top 12 by quantity):",
              ...recommendations.map((item) =>
                String(body.language) === "ar"
                  ? `• ${item.name}: الرصيد ${item.stock}، الوارد المؤكد ${item.incoming}، استهلاك 28 يومًا ${item.used}، مهلة التوريد ${item.leadDays} يوم، حد الطلب ${item.minimum}؛ احتياج التغطية ${item.target}، راجع شراء ${item.units} وحدة.`
                  : `• ${item.name}: ${item.stock} on hand, ${item.incoming} confirmed incoming, ${item.used} used in 28 days, ${item.leadDays}-day lead time, MOQ ${item.minimum}; coverage target ${item.target}, review purchasing ${item.units} units.`
              ),
            ]
            : Number(inventory.eligible_products) === 0
            ? [
              String(body.language) === "ar"
                ? "لا توجد بيانات حركة كافية على مستوى الصنف؛ يلزم 5 حركات على 3 أيام على الأقل قبل التوصية."
                : "There is not enough movement history per item; at least 5 movements across 3 days are required before recommending quantities.",
            ]
            : [
              String(body.language) === "ar"
                ? "لا يوجد صنف مؤهل دون هدف مخزون 14 يومًا وفق الحركات المسجلة."
                : "No eligible item is below its 14-day stock target based on recorded movements.",
            ];
          supplementLimitations.push(
            ...(inventory.limitations as string[]).filter(
              (item): item is string => typeof item === "string",
            ),
          );
        }
        // Operational topics use only their purpose-built aggregate. Marketing
        // keeps the existing offer/coupon facts and appends only two anonymous
        // visit cohorts from the owner-only aggregate endpoint.
        if (operationalTopics.has(String(body.question))) {
          evidence.metrics = selectedOperationalMetrics;
        } else {
          const originalMetrics = Array.isArray(evidence.metrics)
            ? evidence.metrics
            : [];
          const baseMetrics = String(body.question) === "loyalty_marketing"
            ? originalMetrics.filter((metric) =>
              metric && typeof metric === "object" &&
              [
                "loyalty_movements",
                "coupon_redemptions",
                "active_offers",
              ].includes(String((metric as Record<string, unknown>).code))
            )
            : originalMetrics;
          evidence.metrics = [
            ...baseMetrics,
            ...selectedOperationalMetrics,
          ];
        }
        operationalLimitations = String(body.question) === "loyalty_marketing"
          ? analytics.limitations.filter((item): item is string =>
            item ===
              "customer_segments_are_completed_bookings_proxy_and_suppressed_below_20"
          )
          : analytics.limitations.filter((item): item is string =>
            typeof item === "string" && !(
              String(body.question) === "inventory_recommendations" &&
              item ===
                "inventory_units_are_14_day_review_targets_not_purchase_orders_or_lead_time_forecasts"
            ) && !(
              String(body.question) === "staffing" &&
              item ===
                "staffing_metrics_are_booking_pressure_not_headcount_recommendations"
            )
          );
        operationalLimitations.push(...supplementLimitations);
        if (body.question === "suspicious_activity") {
          const varianceResponse = await fetcher(
            `${base}/rest/v1/rpc/get_owner_till_variance_review_analytics`,
            {
              method: "POST",
              headers: h,
              signal,
              body: JSON.stringify({
                p_branch: body.branch_id,
                p_from: body.from,
                p_to: body.to,
              }),
            },
          );
          if (!varianceResponse.ok) {
            return reply(
              varianceResponse.status === 401 ||
                varianceResponse.status === 403
                ? 403
                : 503,
              { code: "owner_till_variance_analytics_unavailable" },
            );
          }
          const variance = object(await boundedJson(varianceResponse, 8192));
          if (
            variance.branch_id !== body.branch_id ||
            variance.scope !== "selected_active_branch" ||
            variance.from !== body.from || variance.to !== body.to ||
            variance.currency !== "EGP"
          ) {
            return reply(503, {
              code: "owner_till_variance_analytics_scope_mismatch",
            });
          }
          const varianceFacts = factsFrom(variance);
          if (
            varianceFacts.length !== 2 ||
            !Array.isArray(variance.limitations)
          ) {
            return reply(503, {
              code: "owner_till_variance_analytics_invalid",
            });
          }
          const priorMetrics = Array.isArray(evidence.metrics)
            ? evidence.metrics
            : [];
          evidence.metrics = [
            ...priorMetrics,
            ...(variance.metrics as unknown[]),
          ];
          operationalLimitations.push(...variance.limitations.filter(
            (item): item is string => typeof item === "string",
          ));
          const reviewResponse = await fetcher(
            `${base}/rest/v1/rpc/get_owner_financial_review_case_counts`,
            {
              method: "POST",
              headers: h,
              signal,
              body: JSON.stringify({
                p_branch: body.branch_id,
                p_from: body.from,
                p_to: body.to,
              }),
            },
          );
          if (!reviewResponse.ok) {
            return reply(
              reviewResponse.status === 401 || reviewResponse.status === 403
                ? 403
                : 503,
              { code: "owner_financial_review_cases_unavailable" },
            );
          }
          const review = object(await boundedJson(reviewResponse, 32768));
          const allowedReviewFields = new Set([
            "branch_id",
            "from",
            "to",
            "scope",
            "review_only",
            "not_proof_of_misconduct",
            "case_count",
            "open_count",
            "open_high_count",
            "limitations",
          ]);
          if (
            Object.keys(review).some((key) => !allowedReviewFields.has(key)) ||
            review.branch_id !== body.branch_id ||
            review.scope !== "selected_active_branch" ||
            review.from !== body.from || review.to !== body.to ||
            review.review_only !== true ||
            review.not_proof_of_misconduct !== true ||
            !Array.isArray(review.limitations) ||
            !Number.isInteger(review.case_count) ||
            !Number.isInteger(review.open_count) ||
            !Number.isInteger(review.open_high_count)
          ) {
            return reply(503, {
              code: "owner_financial_review_counts_scope_invalid",
            });
          }
          evidence.metrics = [
            ...(Array.isArray(evidence.metrics) ? evidence.metrics : []),
            {
              code: "transaction_review_case_count",
              value: review.case_count,
              unit: "count",
              source: "get_owner_financial_review_case_counts",
              count: review.case_count,
              basis: "selected_branch_period",
            },
            {
              code: "transaction_review_open_count",
              value: review.open_count,
              unit: "count",
              source: "get_owner_financial_review_case_counts",
              count: review.case_count,
              basis: "selected_branch_period",
            },
            {
              code: "transaction_review_high_open_count",
              value: review.open_high_count,
              unit: "count",
              source: "get_owner_financial_review_case_counts",
              count: review.case_count,
              basis: "selected_branch_period",
            },
          ];
          operationalLimitations.push(...review.limitations.filter(
            (item): item is string => typeof item === "string",
          ));
        }
      }
      if (body.action === "ask" && body.question === "cash_commitments") {
        const commitmentResponse = await fetcher(
          `${base}/rest/v1/rpc/get_owner_cash_commitment_review`,
          {
            method: "POST",
            headers: h,
            signal,
            body: JSON.stringify({ p_branch: body.branch_id, p_as_of: null }),
          },
        );
        if (!commitmentResponse.ok) {
          return reply(
            commitmentResponse.status === 401 ||
              commitmentResponse.status === 403
              ? 403
              : 503,
            { code: "owner_cash_commitments_unavailable" },
          );
        }
        const commitments = object(
          await boundedJson(commitmentResponse, 8192),
        );
        if (
          commitments.branch_id !== body.branch_id ||
          commitments.scope !== "selected_active_branch" ||
          !/^\d{4}-\d{2}-\d{2}$/.test(String(commitments.as_of)) ||
          commitments.currency !== "EGP" || commitments.horizon_days !== 30 ||
          !Array.isArray(commitments.limitations)
        ) return reply(503, { code: "owner_cash_commitments_invalid" });
        const metricSpecs = [
          ["expense_overdue_amount", "overdue_amount", "overdue_count"],
          ["expense_due_30d_amount", "due_30d_amount", "due_30d_count"],
          ["expense_due_later_amount", "due_later_amount", "due_later_count"],
          [
            "expense_unknown_due_amount",
            "unknown_due_amount",
            "unknown_due_count",
          ],
          [
            "payroll_unknown_due_amount",
            "payroll_unknown_due_amount",
            "payroll_unknown_due_count",
          ],
        ] as const;
        const commitmentMetrics = metricSpecs.map(
          ([code, amountKey, countKey]) => {
            const value = commitments[amountKey];
            const count = commitments[countKey];
            if (
              typeof value !== "number" || !Number.isFinite(value) ||
              value < 0 || !Number.isSafeInteger(count) || Number(count) < 0
            ) {
              throw Error("Invalid cash commitment metric");
            }
            return {
              code,
              value,
              unit: "EGP",
              source: "get_owner_cash_commitment_review",
              count,
              basis: "current_horizon",
            };
          },
        );
        evidence.metrics = commitmentMetrics;
        commitmentLimitations = commitments.limitations.filter(
          (item): item is string => typeof item === "string",
        );
      }
      if (
        body.action === "ask" && body.question === "comprehensive_cash_flow"
      ) {
        const response = await fetcher(
          `${base}/rest/v1/rpc/get_owner_comprehensive_cash_flow_forecast`,
          {
            method: "POST",
            headers: h,
            signal,
            body: JSON.stringify({ p_branch: body.branch_id, p_as_of: null }),
          },
        );
        if (!response.ok) {
          return reply(
            response.status === 401 || response.status === 403 ? 403 : 503,
            { code: "owner_cash_flow_forecast_unavailable" },
          );
        }
        const forecast = object(await boundedJson(response, 32768));
        const expectedDays = [7, 30, 90];
        if (
          forecast.branch_id !== body.branch_id ||
          forecast.scope !== "selected_active_branch" ||
          forecast.currency !== "EGP" ||
          !/^\d{4}-\d{2}-\d{2}$/.test(String(forecast.as_of)) ||
          !Array.isArray(forecast.horizons) || forecast.horizons.length !== 3 ||
          forecast.horizons.some((item, index) =>
            !item || typeof item !== "object" ||
            (item as Record<string, unknown>).days !== expectedDays[index] ||
            (item as Record<string, unknown>).as_of !== forecast.as_of ||
            (item as Record<string, unknown>).complete !== false
          ) ||
          !Array.isArray(forecast.limitations) ||
          forecast.limitations.length > 32 ||
          forecast.limitations.some((item) => typeof item !== "string")
        ) {
          return reply(503, { code: "owner_cash_flow_forecast_invalid" });
        }
        const history = object(forecast.history);
        const validCount = (value: unknown) =>
          Number.isSafeInteger(value) && Number(value) >= 0;
        const validAmount = (value: unknown) =>
          value === null ||
          typeof value === "number" && Number.isFinite(value) &&
            Math.abs(value) <= 1e12;
        if (
          !validCount(history.invoice_count) ||
          !validCount(history.payment_event_count)
        ) {
          return reply(503, { code: "owner_cash_flow_history_invalid" });
        }
        const metricSpecs = [
          ["revenue", "expected_invoiced_revenue", "EGP", "invoice_count"],
          [
            "collections",
            "expected_collections_total",
            "EGP",
            "payment_event_count",
          ],
          ["cash", "expected_cash_collections", "EGP", "payment_event_count"],
          [
            "fixed",
            "fixed_expense_due_known",
            "EGP",
            "fixed_expense_due_count",
          ],
          [
            "variable",
            "expected_variable_outflow",
            "EGP",
            "variable_expense_due_count",
          ],
          [
            "liquidity",
            "projected_known_liquidity",
            "EGP",
            "payment_event_count",
          ],
          ["deficit", "deficit_alert", "count", "payment_event_count"],
        ] as const;
        const metrics: Array<Record<string, unknown>> = [];
        for (
          const item of forecast.horizons as Array<Record<string, unknown>>
        ) {
          const days = Number(item.days);
          for (const [prefix, field, unit, countField] of metricSpecs) {
            const raw = item[field];
            if (
              prefix === "deficit"
                ? typeof raw !== "boolean"
                : !validAmount(raw)
            ) {
              return reply(503, { code: "owner_cash_flow_metric_invalid" });
            }
            const count = countField === "invoice_count" ||
                countField === "payment_event_count"
              ? history[countField]
              : prefix === "variable"
              ? history.paid_variable_expense_count
              : item[countField];
            if (!validCount(count)) {
              return reply(503, {
                code: "owner_cash_flow_metric_count_invalid",
              });
            }
            metrics.push({
              code: `cashflow_${prefix}_${days}d`,
              value: prefix === "deficit" ? (raw === true ? 1 : 0) : raw,
              unit,
              source: "get_owner_comprehensive_cash_flow_forecast",
              count: Number(count),
              basis: prefix === "deficit"
                ? `partial_${days}d_alert_indicator`
                : `partial_${days}d`,
            });
          }
        }
        const openingBalance = forecast.opening_balance === null
          ? null
          : object(forecast.opening_balance);
        if (openingBalance !== null && openingBalance.owner_attested !== true) {
          return reply(503, { code: "owner_cash_flow_balance_invalid" });
        }
        for (
          const [code, field] of [
            ["cashflow_opening_cash", "cash"],
            ["cashflow_opening_bank", "bank"],
          ] as const
        ) {
          const value = openingBalance?.[field] ?? null;
          if (!validAmount(value)) {
            return reply(503, { code: "owner_cash_flow_balance_invalid" });
          }
          metrics.push({
            code,
            value,
            unit: "EGP",
            source: "get_owner_comprehensive_cash_flow_forecast",
            count: openingBalance === null ? 0 : 1,
            basis: "owner_attested_latest_24h",
          });
        }
        const month = (forecast.horizons as Array<Record<string, unknown>>)[1];
        const extras = [
          [
            "cashflow_payroll_unknown_30d",
            forecast.payroll_due_date_unknown_amount,
            forecast.payroll_due_date_unknown_count,
            "payment_timing_unknown_30d",
          ],
          [
            "cashflow_operational_commission_unknown_30d",
            month.operational_commission_payment_status_unknown,
            month.operational_commission_payment_status_unknown_count,
            "payment_timing_unknown_30d",
          ],
          [
            "cashflow_employee_commission_unknown_30d",
            month.employee_commission_payment_timing_unknown,
            month.employee_commission_payment_timing_unknown_count,
            "payment_timing_unknown_30d",
          ],
          [
            "cashflow_purchase_unknown_30d",
            month.purchase_orders_payment_timing_unknown,
            month.purchase_orders_payment_timing_unknown_count,
            "payment_timing_unknown_30d",
          ],
          [
            "cashflow_unpaid_expenses_unknown_30d",
            month.unpaid_expenses_due_date_unknown_or_after_horizon,
            month.unpaid_expenses_due_date_unknown_or_after_horizon_count,
            "due_date_unknown_or_after_30d",
          ],
        ] as const;
        for (const [code, value, count, basis] of extras) {
          if (!validAmount(value) || !validCount(count)) {
            return reply(503, { code: "owner_cash_flow_obligation_invalid" });
          }
          metrics.push({
            code,
            value,
            unit: "EGP",
            source: "get_owner_comprehensive_cash_flow_forecast",
            count: Number(count),
            basis,
          });
        }
        evidence.metrics = metrics;
        cashFlowLimitations = forecast.limitations as string[];
      }
      // Only this closed template router can answer; paid configuration is ignored.
      if (body.action === "ask") {
        const answer = answerEvidence(
          evidence,
          String(body.question),
          body.language as "ar" | "en",
        );
        if (answer) {
          const reviewLines = [
            ...(inventoryReviewLines ?? []),
            ...(staffingReviewLines ?? []),
            ...(serviceOperationsLines ?? []),
            ...(fleetReceivableReviewLines ?? []),
          ];
          const renderedAnswer = reviewLines.length > 0
            ? {
              ...answer,
              answer: [...reviewLines, answer.answer].join("\n"),
            }
            : answer;
          const limitations = answer.topic === "profit" &&
              answer.facts.some((fact) =>
                fact.id === "confirmed_net_profit" &&
                fact.value !== null
              )
            ? answer.limitations.filter((item) =>
              item !== "incomplete_costs_no_actual_profit"
            )
            : answer.limitations;
          return reply(200, {
            ...renderedAnswer,
            limitations: [
              ...new Set([
                ...limitations,
                ...operationalLimitations,
                ...commitmentLimitations,
                ...cashFlowLimitations,
              ]),
            ],
            period: { from: body.from, to: body.to },
            branch_id: body.branch_id,
            scope: "selected_active_branch",
          });
        }
        return reply(503, {
          code: "free_engine_unavailable",
          reason: "unsupported_question_or_missing_evidence",
          available: false,
          paid_provider_allowed: false,
          supported_questions: supportedQuestions,
        });
      }
      return reply(body.action === "status" ? 200 : 503, {
        available: false,
        mode: "free_only",
        code: "free_engine_unavailable",
        paid_provider_allowed: false,
        ...(body.action === "status"
          ? {
            free_assistant: {
              available: factsFrom(evidence).length > 0,
              mode: "free_evidence_templates",
              supported_questions: supportedQuestions,
              execution_supported: false,
            },
          }
          : {}),
      });
    } catch {
      return reply(503, { code: "advisor_unavailable" });
    }
  };
}
