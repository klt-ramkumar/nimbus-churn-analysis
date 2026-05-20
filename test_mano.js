// ============================================================
// RoaDo Data Analyst Challenge — MongoDB Queries
// Database: nimbus_events
// Focus Area: Option A — Customer Churn & Retention Analysis
// ============================================================
// HOW TO RUN:
// mongosh nimbus_events "D:\Roado\queries.js"
// ============================================================

// ============================================================
// Q1: Average sessions per user per week + percentiles
// DATA QUALITY: Mixed field names (customer_id vs customerId)
// and mixed timestamp formats handled using $ifNull
// RESULTS: avg 1.09 sessions/week, p50 duration = 30 mins
// ============================================================

print("\n========== Q1: Sessions per User per Week ==========")
printjson(db.user_activity_logs.aggregate([
  {
    $addFields: {
      norm_customer_id: { $ifNull: ["$customer_id", { $toInt: "$customerId" }] },
      week: { $week: { $toDate: "$timestamp" } },
      year: { $year: { $toDate: "$timestamp" } }
    }
  },
  {
    $group: {
      _id: { customer_id: "$norm_customer_id", week: "$week", year: "$year" },
      sessions_that_week: { $sum: 1 },
      durations: { $push: "$session_duration_sec" }
    }
  },
  {
    $group: {
      _id: "$_id.customer_id",
      avg_sessions_per_week: { $avg: "$sessions_that_week" },
      all_durations: { $push: "$durations" }
    }
  },
  {
    $addFields: {
      flat_durations: {
        $reduce: { input: "$all_durations", initialValue: [], in: { $concatArrays: ["$$value", "$$this"] } }
      }
    }
  },
  {
    $group: {
      _id: null,
      avg_sessions_per_week: { $avg: "$avg_sessions_per_week" },
      all_durations: { $push: "$flat_durations" }
    }
  },
  {
    $addFields: {
      flat_all: {
        $reduce: { input: "$all_durations", initialValue: [], in: { $concatArrays: ["$$value", "$$this"] } }
      }
    }
  },
  {
    $project: {
      _id: 0,
      avg_sessions_per_week: { $round: ["$avg_sessions_per_week", 2] },
      p25_duration_sec: { $arrayElemAt: [{ $percentile: { input: "$flat_all", p: [0.25], method: "approximate" }}, 0] },
      p50_duration_sec: { $arrayElemAt: [{ $percentile: { input: "$flat_all", p: [0.50], method: "approximate" }}, 0] },
      p75_duration_sec: { $arrayElemAt: [{ $percentile: { input: "$flat_all", p: [0.75], method: "approximate" }}, 0] }
    }
  }
]).toArray())


// ============================================================
// Q2: Feature DAU + 7-day retention rate
// KEY INSIGHT: time_tracking stickiest (5.3% retention)
// All features have low DAU (~1.1-1.2) — low feature adoption
// ============================================================

print("\n========== Q2: Feature DAU + 7-Day Retention ==========")
printjson(db.user_activity_logs.aggregate([
  { $match: { event_type: "feature_click", feature: { $exists: true, $ne: null } } },
  {
    $addFields: {
      norm_customer_id: { $ifNull: ["$customer_id", { $toInt: "$customerId" }] },
      event_date_str: { $dateToString: { format: "%Y-%m-%d", date: { $toDate: "$timestamp" } } },
      event_date: { $toDate: "$timestamp" }
    }
  },
  {
    $group: {
      _id: { feature: "$feature", customer_id: "$norm_customer_id" },
      first_use: { $min: "$event_date" },
      last_use: { $max: "$event_date" },
      total_uses: { $sum: 1 },
      use_dates: { $addToSet: "$event_date_str" }
    }
  },
  {
    $addFields: {
      days_between: { $divide: [{ $subtract: ["$last_use", "$first_use"] }, { $multiply: [1000, 60, 60, 24] }] }
    }
  },
  {
    $addFields: {
      returned_within_7_days: {
        $cond: [{ $and: [{ $gt: ["$total_uses", 1] }, { $lte: ["$days_between", 7] }] }, 1, 0]
      }
    }
  },
  { $unwind: "$use_dates" },
  {
    $group: {
      _id: { feature: "$_id.feature", date: "$use_dates" },
      daily_users: { $sum: 1 },
      retained_count: { $sum: "$returned_within_7_days" }
    }
  },
  {
    $group: {
      _id: "$_id.feature",
      avg_dau: { $avg: "$daily_users" },
      total_user_days: { $sum: "$daily_users" },
      total_retained: { $sum: "$retained_count" },
      total_days: { $sum: 1 }
    }
  },
  {
    $project: {
      _id: 0,
      feature: "$_id",
      avg_daily_active_users: { $round: ["$avg_dau", 1] },
      total_active_days: "$total_days",
      retention_rate_pct: {
        $round: [{ $multiply: [{ $divide: ["$total_retained", { $max: ["$total_user_days", 1] }] }, 100] }, 1]
      }
    }
  },
  { $sort: { retention_rate_pct: -1 } }
]).toArray())


// ============================================================
// Q3: Onboarding Funnel — dropoff at each stage
// KEY INSIGHT: Only 24.6% complete full onboarding!
// Biggest dropoff: first_project → invited_teammate (44.9%)
// ============================================================

print("\n========== Q3: Onboarding Funnel Analysis ==========")
printjson(db.onboarding_events.aggregate([
  {
    $addFields: {
      norm_customer_id: { $ifNull: ["$customer_id", { $toInt: "$customerId" }] }
    }
  },
  {
    $match: {
      step: { $in: ["signup", "first_login", "workspace_created", "first_project", "invited_teammate"] },
      completed: true
    }
  },
  {
    $group: {
      _id: "$norm_customer_id",
      completed_steps: { $addToSet: "$step" }
    }
  },
  {
    $addFields: {
      did_signup:           { $in: ["signup",            "$completed_steps"] },
      did_first_login:      { $in: ["first_login",       "$completed_steps"] },
      did_workspace:        { $in: ["workspace_created", "$completed_steps"] },
      did_first_project:    { $in: ["first_project",     "$completed_steps"] },
      did_invited_teammate: { $in: ["invited_teammate",  "$completed_steps"] }
    }
  },
  {
    $group: {
      _id: null,
      total_signup:           { $sum: { $cond: ["$did_signup",           1, 0] } },
      total_first_login:      { $sum: { $cond: ["$did_first_login",      1, 0] } },
      total_workspace:        { $sum: { $cond: ["$did_workspace",        1, 0] } },
      total_first_project:    { $sum: { $cond: ["$did_first_project",    1, 0] } },
      total_invited_teammate: { $sum: { $cond: ["$did_invited_teammate", 1, 0] } }
    }
  },
  {
    $project: {
      _id: 0,
      signup:            "$total_signup",
      first_login:       "$total_first_login",
      workspace_created: "$total_workspace",
      first_project:     "$total_first_project",
      invited_teammate:  "$total_invited_teammate",
      dropoff_signup_to_login:        { $round: [{ $multiply: [{ $subtract: [1, { $divide: ["$total_first_login",      { $max: ["$total_signup",        1] }] }] }, 100] }, 1] },
      dropoff_login_to_workspace:     { $round: [{ $multiply: [{ $subtract: [1, { $divide: ["$total_workspace",        { $max: ["$total_first_login",   1] }] }] }, 100] }, 1] },
      dropoff_workspace_to_project:   { $round: [{ $multiply: [{ $subtract: [1, { $divide: ["$total_first_project",    { $max: ["$total_workspace",     1] }] }] }, 100] }, 1] },
      dropoff_project_to_teammate:    { $round: [{ $multiply: [{ $subtract: [1, { $divide: ["$total_invited_teammate", { $max: ["$total_first_project", 1] }] }] }, 100] }, 1] },
      overall_conversion_pct:         { $round: [{ $multiply: [{ $divide: ["$total_invited_teammate", { $max: ["$total_signup", 1] }] }, 100] }, 1] }
    }
  }
]).toArray())


// ============================================================
// Q4: Top 20 Upsell Targets (most engaged users)
// Engagement Score = events + (features x 10) + (duration/100)
// KEY INSIGHT: Customer 181 used 11/13 features — top target!
// ============================================================

print("\n========== Q4: Top 20 Upsell Targets ==========")
printjson(db.user_activity_logs.aggregate([
  {
    $addFields: {
      norm_customer_id: { $ifNull: ["$customer_id", { $toInt: "$customerId" }] }
    }
  },
  {
    $group: {
      _id: "$norm_customer_id",
      total_events: { $sum: 1 },
      unique_features: { $addToSet: "$feature" },
      avg_session_duration: { $avg: "$session_duration_sec" },
      last_active: { $max: { $toDate: "$timestamp" } },
      first_active: { $min: { $toDate: "$timestamp" } }
    }
  },
  {
    $addFields: {
      feature_count: { $size: "$unique_features" },
      engagement_score: {
        $add: [
          "$total_events",
          { $multiply: [{ $size: "$unique_features" }, 10] },
          { $divide: [{ $ifNull: ["$avg_session_duration", 0] }, 100] }
        ]
      }
    }
  },
  { $sort: { engagement_score: -1 } },
  { $limit: 20 },
  {
    $project: {
      _id: 0,
      customer_id: "$_id",
      total_events: 1,
      feature_count: 1,
      avg_session_duration_sec: { $round: ["$avg_session_duration", 0] },
      engagement_score: { $round: ["$engagement_score", 1] },
      last_active:  { $dateToString: { format: "%Y-%m-%d", date: "$last_active" } },
      first_active: { $dateToString: { format: "%Y-%m-%d", date: "$first_active" } }
    }
  }
]).toArray())

print("\n========== All queries completed! ==========")