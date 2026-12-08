//! 程序生成研究问题、证据缺口与下一步；模型观点不能决定资料是否充分。
use crate::financial_metrics;
use chrono::{DateTime, Utc};
use serde_json::{Value, json};

pub const VERSION: &str = "financial-research-v1";

pub fn model_status(snapshot: &Value, stage: &str, offset: usize) -> Value {
    let mut state = status(snapshot, stage);
    let records = state["financial_metrics"]["records"]
        .as_array()
        .cloned()
        .unwrap_or_default();
    state["financial_metrics"]["records"] =
        json!(records.iter().skip(offset).take(8).collect::<Vec<_>>());
    state["metric_count"] = json!(records.len());
    for q in state["questions"].as_array_mut().into_iter().flatten() {
        if let Some(ids) = q["evidence_ids"].as_array_mut() {
            ids.truncate(6);
        }
    }
    if let Some(gaps) = state["financial_metrics"]["gaps"].as_array_mut() {
        gaps.truncate(4);
    }
    if let Some(checks) = state["financial_metrics"]["checks"].as_array_mut() {
        checks.truncate(4);
    }
    state["next_offset"] = if offset + 8 < records.len() {
        json!(offset + 8)
    } else {
        Value::Null
    };
    // 指标身份绑定原始快照；仅替换证据引用，不按模型短编号重算指标ID。
    let mut serialized = state.to_string();
    for (alias, canonical) in crate::model::citation_aliases(snapshot) {
        serialized = serialized.replace(&json!(canonical).to_string(), &json!(alias).to_string());
    }
    serde_json::from_str(&serialized).expect("JSON证据编号替换保持结构")
}

pub fn contract(snapshot: &Value, stage: &str, now: DateTime<Utc>) -> Value {
    json!({"version":VERSION,"stage":stage,"instrument_id":snapshot["symbol"],"knowledge_cutoff":now.to_rfc3339(),"horizon":"medium","historical_pit":false,"privacy":"public_research_only","numeric_policy":"source_or_rust_metric_refs"})
}
fn requirement(
    id: &str,
    question: &str,
    operations: &[&str],
    next: &[&str],
    snapshot: &Value,
) -> Value {
    let evidence: Vec<_> = snapshot["evidence"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|e| {
            operations.contains(&e["operation"].as_str().unwrap_or(""))
                && e["source"] != "project_research_framework"
                && e["data"]
                    .as_object()
                    .is_some_and(|d| d.values().any(|v| !v.is_null()))
        })
        .map(|e| e["evidence_id"].clone())
        .collect();
    json!({"id":id,"question":question,"state":if evidence.is_empty(){"unresolved"}else{"evidence_available"},"evidence_ids":evidence,"next_operations":next,"notice":"取得相关资料不等于问题已经得到证明"})
}

pub fn status(snapshot: &Value, stage: &str) -> Value {
    let mut questions = vec![];
    let specs: Vec<(&str, &str, Vec<&str>)> = match stage {
        "profile" => vec![
            (
                "business",
                "公司靠什么赚钱，主营是否支持概念叙事",
                vec![
                    "CompanyBasicInfo",
                    "MainOperIncData",
                    "MangOperationAnalysis",
                ],
            ),
            (
                "business_validation",
                "经营判断有哪些独立经营资料支持或反对",
                vec!["OperationalData", "ProcurementAndSales", "MainOperIncData"],
            ),
        ],
        "financials" => vec![
            (
                "profit_quality",
                "收入、利润与现金回款是否一致",
                vec!["FinancialStatement"],
            ),
            (
                "financial_risk",
                "资产负债压力及一次性因素是什么",
                vec![
                    "FinancialAnalysis",
                    "OtherReceivAgingDist",
                    "RelatedTransaction",
                ],
            ),
        ],
        "estimates" => vec![
            (
                "consensus",
                "预测年度、截面和实际指标是否可比",
                vec!["ConsensusExpectation", "ConsensusExpectationDetail"],
            ),
            (
                "disclosure",
                "正式业绩、预告和快报有哪些差异",
                vec![
                    "FinancialStatement",
                    "PerformanceForecast",
                    "PerformanceExpress",
                ],
            ),
        ],
        "valuation" | "screen_compare" => vec![
            (
                "valuation_basis",
                "来源估值的价格和分母是什么时点",
                vec!["AShareLiveQuote", "StockValueAnalysis"],
            ),
            (
                "comparable_peers",
                "同业的业务、期间与财务口径能否比较",
                vec![
                    "ValueAnalysisComparison",
                    "FinancialRatioComparison",
                    "FinancialDataComparison",
                ],
            ),
        ],
        "risk" | "risks" => vec![
            (
                "disclosure_risk",
                "最强反证和事件实施状态是什么",
                vec!["AShareAnnouncement"],
            ),
            (
                "governance",
                "质押、解禁、违规或诉讼能否推翻判断",
                vec![
                    "StockPledge",
                    "RestrictedStockLifting",
                    "StockSuitArbitration",
                    "StockViolationPenalty",
                ],
            ),
        ],
        "overview" => vec![
            (
                "universe",
                "行业分类、样本与未覆盖成员是什么",
                vec!["IndustryConstituentStocks", "ConceptConstituentStocks"],
            ),
            (
                "industry_fundamentals",
                "行业整体和成分样本的盈利是否一致",
                vec!["IndustryFinancialAnalysis"],
            ),
        ],
        "chain" => vec![
            (
                "transmission",
                "需求如何通过量价、成本传导到利润",
                vec![
                    "OperationalData",
                    "IndustryFinancialAnalysis",
                    "MainOperIncData",
                ],
            ),
            (
                "exposure",
                "公司有多少实际业务敞口",
                vec!["MainOperIncData", "CompanyBasicInfo"],
            ),
        ],
        "drivers" => vec![
            (
                "industry_drivers",
                "景气、盈利与资金是否相互支持",
                vec![
                    "IndustryFinancialAnalysis",
                    "IndustryCapitalFlow",
                    "ConceptCapitalFlow",
                ],
            ),
            (
                "catalyst",
                "催化是报道、发布还是已经生效",
                vec!["PolicyMeetingsList", "AShareAnnouncement", "NewsInfoList"],
            ),
        ],
        "screen_candidates" => vec![
            (
                "candidate_quality",
                "满足条件后经营质量是否可持续",
                vec![
                    "FinancialStatement",
                    "FinancialAnalysis",
                    "CompanyBasicInfo",
                ],
            ),
            (
                "candidate_counter",
                "哪些反证限制了候选结论",
                vec!["StockPledge", "StockViolationPenalty", "AShareAnnouncement"],
            ),
        ],
        _ => vec![
            (
                "factual_basis",
                "核心判断是否有经营或财务事实锚定",
                vec![
                    "FinancialStatement",
                    "FinancialAnalysis",
                    "CompanyBasicInfo",
                    "IndustryFinancialAnalysis",
                ],
            ),
            (
                "counter_evidence",
                "最强反方解释及失效条件是什么",
                vec![
                    "AShareAnnouncement",
                    "StockViolationPenalty",
                    "ResearchReport",
                    "IndustryFinancialAnalysis",
                ],
            ),
        ],
    };
    for (id, q, ops) in specs {
        questions.push(requirement(id, q, &ops, &ops, snapshot));
    }
    let mut financial = financial_metrics::build(snapshot);
    if stage == "financials" {
        let has_profit = financial["records"]
            .as_array()
            .into_iter()
            .flatten()
            .any(|r| r["status"] == "available" && r["metric_id"] == "parent_net_profit");
        let has_cash = financial["checks"]
            .as_array()
            .is_some_and(|v| !v.is_empty());
        let refs: std::collections::BTreeSet<_> = financial["records"]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|r| {
                r["status"] == "available"
                    && ["parent_net_profit", "operating_cash_flow"]
                        .contains(&r["metric_id"].as_str().unwrap_or(""))
            })
            .flat_map(|r| {
                r["source_evidence_ids"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(Value::as_str)
            })
            .collect();
        questions.push(json!({"id":"aligned_cashflow","question":"能否按同主体、同期间、同合并范围核对利润与现金流","state":if has_profit && has_cash{"evidence_available"}else{"unresolved"},"next_operations":["FinancialStatement"],"evidence_ids":refs,"notice":"缺少核算口径、币种或合并范围时不推导比率"}));
    }
    let industry = snapshot["evidence"]
        .as_array()
        .into_iter()
        .flatten()
        .find_map(|e| e["data"]["industrysw"].as_str())
        .unwrap_or("");
    let method = if industry.is_empty() {
        "unverified"
    } else if ["银行", "保险", "证券", "非银金融", "多元金融"]
        .iter()
        .any(|s| industry.contains(s))
    {
        "financial_institution"
    } else {
        "operating_company"
    };
    if method == "financial_institution" && stage == "financials" {
        questions = vec![
            requirement(
                "institution_return",
                "金融机构的经营回报、息差/承保/手续费等专项指标如何变化",
                &["FinInstSpecialIndicator", "FinancialAnalysis"],
                &["FinInstSpecialIndicator", "FinancialAnalysis"],
                snapshot,
            ),
            requirement(
                "institution_asset_quality",
                "资产质量、资本与风险暴露能否支持盈利判断",
                &["FinInstSpecialIndicator"],
                &["FinInstSpecialIndicator"],
                snapshot,
            ),
        ];
    }
    // 金融机构各阶段均不能套用普通企业的利润回款背离模板。
    if method == "financial_institution" {
        financial["checks"] = json!([]);
    }
    if method == "unverified" && stage == "financials" {
        questions.push(json!({"id":"sector_classification","question":"核实所属行业及是否为金融机构，再选择适用指标","state":"unresolved","next_operations":["CompanyBasicInfo"],"evidence_ids":[]}));
    }
    let unresolved = questions
        .iter()
        .filter(|q| q["state"] == "unresolved")
        .count();
    let next: std::collections::BTreeSet<_> = questions
        .iter()
        .filter(|q| q["state"] == "unresolved")
        .flat_map(|q| {
            q["next_operations"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(Value::as_str)
        })
        .collect();
    json!({"version":VERSION,"contract":snapshot["research_contract"],"questions":questions,"unresolved_count":unresolved,"next_operations":next,"financial_metrics":financial,"sector_method":method,"method_rules":if method=="financial_institution"{"优先FinInstSpecialIndicator及资产质量、资本和回报指标；不套普通企业存货、现金流或EV/EBITDA框架"}else{"检验需求/量价/成本到盈利和回款的传导；同业先验证业务可比性"},"sufficiency":if unresolved==0{"candidate"}else{"partial"},"notice":"程序提供核对线索，不能保证金融语义正确；没有完整历史可用时点，不是PIT研究"})
}

pub fn audit(report: &Value, snapshot: &Value, stage: &str) -> Value {
    let plan = status(snapshot, stage);
    let mut issues = vec![];
    let mut warnings = vec![];
    let metrics = plan["financial_metrics"]["records"]
        .as_array()
        .cloned()
        .unwrap_or_default();
    for (index, c) in report["claims"]
        .as_array()
        .into_iter()
        .flatten()
        .enumerate()
    {
        for reference in c["metric_refs"].as_array().into_iter().flatten() {
            let record = metrics.iter().find(|r| {
                r["id"] == *reference
                    && ["available", "source_value"].contains(&r["status"].as_str().unwrap_or(""))
            });
            if record.is_none_or(|r| {
                !r["source_evidence_ids"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .all(|id| c["evidence_ids"].as_array().is_some_and(|v| v.contains(id)))
            }) {
                issues.push(json!({"code":"invalid_metric_reference","claim_number":index+1,"message":"指标不存在、口径不可用或没有引用全部原始证据"}));
            }
        }
        let financial = c["evidence_ids"]
            .as_array()
            .into_iter()
            .flatten()
            .any(|id| {
                snapshot["evidence"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .any(|e| e["evidence_id"] == *id && e["operation"] == "FinancialStatement")
            });
        if financial
            && snapshot["research_contract"].is_object()
            && c["metric_refs"].as_array().is_none_or(|v| v.is_empty())
            && c["text"]
                .as_str()
                .is_some_and(|s| s.chars().any(|c| c.is_ascii_digit()))
        {
            issues.push(json!({"code":"financial_metric_reference_required","claim_number":index+1,"message":"财务数字必须引用已核对主体、指标、单位和期间的metric_refs；口径不明时只说明缺口"}));
        }
    }
    let thesis = report["research_thesis"].as_object();
    if thesis.is_none() {
        warnings.push(json!({"code":"research_thesis_missing","message":"未形成结构化研究命题，报告仅为部分结果"}));
    }
    if let Some(t) = thesis {
        let valid = t
            .get("invalidation_condition")
            .and_then(Value::as_str)
            .is_some_and(|s| !s.trim().is_empty())
            && t.get("follow_up")
                .and_then(Value::as_str)
                .is_some_and(|s| !s.trim().is_empty());
        if !valid {
            issues.push(json!({"code":"thesis_not_falsifiable","message":"研究命题必须有明确失效条件与下一步核对事项"}));
        }
        for key in ["supporting_claims", "opposing_claims"] {
            if t.get(key).and_then(Value::as_array).is_none_or(|a| {
                a.iter().any(|v| {
                    v.as_u64().is_none_or(|n| {
                        n == 0 || n > report["claims"].as_array().map_or(0, Vec::len) as u64
                    })
                })
            }) {
                issues.push(json!({"code":"thesis_claim_reference","message":"研究命题只能引用本报告已有条目编号"}));
            }
            if t.get(key)
                .and_then(Value::as_array)
                .is_some_and(|a| a.is_empty())
            {
                warnings.push(json!({"code":"thesis_evidence_unresolved","message":"支持或反证尚未落实到本报告条目，命题保持未决"}));
            }
        }
    }
    let mut answered = std::collections::BTreeSet::new();
    for answer in report["research_answers"].as_array().into_iter().flatten() {
        let key = answer["question_id"].as_str().unwrap_or("");
        let question = plan["questions"]
            .as_array()
            .into_iter()
            .flatten()
            .find(|q| q["id"] == key);
        let refs = answer["claim_numbers"]
            .as_array()
            .cloned()
            .unwrap_or_default();
        let claims = report["claims"].as_array().cloned().unwrap_or_default();
        if question.is_none()
            || !answered.insert(key)
            || refs
                .iter()
                .any(|n| n.as_u64().is_none_or(|n| n == 0 || n > claims.len() as u64))
        {
            issues.push(json!({"code":"research_answer_reference","message":"问题答复引用未知问题、重复问题或无效条目"}));
            continue;
        }
        if answer["state"] != "unresolved" {
            let q = question.unwrap();
            let linked = refs
                .iter()
                .filter_map(|n| n.as_u64())
                .filter_map(|n| claims.get(n as usize - 1))
                .any(|c| {
                    c["evidence_ids"]
                        .as_array()
                        .into_iter()
                        .flatten()
                        .any(|id| {
                            q["evidence_ids"]
                                .as_array()
                                .is_some_and(|ids| ids.contains(id))
                        })
                });
            if q["state"] == "unresolved" || refs.is_empty() || !linked {
                issues.push(json!({"code":"research_answer_not_supported","question_id":key,"message":"不能在缺少该问题证据时标记已核实"}));
            }
        } else {
            warnings.push(json!({"code":"research_question_unresolved","question_id":key}));
        }
    }
    if answered.len() != plan["questions"].as_array().map_or(0, Vec::len) {
        warnings
            .push(json!({"code":"research_answers_missing","message":"部分研究问题尚未逐项回答"}));
    }
    let cutoff = snapshot["research_contract"]["knowledge_cutoff"]
        .as_str()
        .and_then(|s| DateTime::parse_from_rfc3339(s).ok());
    if let Some(cutoff) = cutoff {
        for e in snapshot["evidence"].as_array().into_iter().flatten() {
            if e["operation"] == "FinancialStatement" {
                let end = e["data"]["date"].as_str().and_then(|s| {
                    ["%Y-%m-%d", "%Y%m%d"]
                        .into_iter()
                        .find_map(|f| chrono::NaiveDate::parse_from_str(s, f).ok())
                });
                let day = cutoff
                    .with_timezone(&chrono::FixedOffset::east_opt(28800).unwrap())
                    .date_naive();
                if end.is_some_and(|end| end > day) {
                    issues.push(json!({"code":"future_financial_period","evidence_id":e["evidence_id"],"message":"财务实际值的报告期晚于研究截止日，不能当作已实现事实"}));
                }
            }
            if e["available_at"]
                .as_str()
                .and_then(|s| DateTime::parse_from_rfc3339(s).ok())
                .is_some_and(|at| at > cutoff)
            {
                issues.push(json!({"code":"future_evidence","evidence_id":e["evidence_id"],"message":"资料可用时点晚于研究截止点"}));
            }
        }
    }
    let state = if plan["unresolved_count"] == 0 && warnings.is_empty() && issues.is_empty() {
        "complete"
    } else {
        "partial"
    };
    let thesis_state = if thesis.is_none() || !warnings.is_empty() {
        "unresolved"
    } else {
        "challenged"
    };
    json!({"passed":issues.is_empty(),"issues":issues,"warnings":warnings,"sufficiency":state,"thesis_state":thesis_state,"research_state":plan})
}
