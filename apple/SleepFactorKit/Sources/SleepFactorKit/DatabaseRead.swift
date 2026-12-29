import Foundation

/// The tables the app loads, and the only columns it asks for.
public struct DatabaseRead: Sendable {
    public let table: String
    public let columns: String
    /// The column that must equal the person's id. Built-in drinks belong to nobody, so that table relies on
    /// the database's own row rules.
    public let owner: String?
    /// Orders rows without ties, because the server returns at most 1,000 at a time.
    public let order: [String]
    /// The column that limits how far back to read.
    public let since: String?

    /// The most rows the server returns in one answer.
    public static let pageSize = 1000

    public static let profile = DatabaseRead(
        table: "users", columns: "First_name,notification_time,morning_checkin_time,onboarding_completed_at",
        owner: "id", order: ["id"], since: nil)

    public static let habits = DatabaseRead(
        table: "habits",
        columns: "id,name,type,unit,is_custom,is_active,is_pinned,priority,half_life_hours,drug_threshold_percent,log_as_no_by_default,created_at",
        owner: "user_id", order: ["id"], since: nil)

    public static let logs = DatabaseRead(
        table: "habit_logs", columns: "habit_id,date,value,numeric_value,source,exclude_from_insights",
        owner: "user_id", order: ["date", "id"], since: "date")

    public static let drinks = DatabaseRead(
        table: "habit_consumption_events",
        columns: "id,habit_id,consumed_at,amount,drink_type,volume,logged_intake_basis,logged_volume_ml,logged_serving_count,logged_serving_profile_id,logged_abv_percent",
        owner: "user_id", order: ["consumed_at", "id"], since: "consumed_at")

    public static let options = DatabaseRead(
        table: "consumption_options",
        columns: "id,habit_id,preset_scope,name,drug_amount,default_volume,serving_unit,drug_unit,icon,is_active,intake_basis,reference_volume_ml,reference_serving_count,serving_profiles,default_abv_percent",
        owner: nil, order: ["id"], since: nil)

    public static let nights = DatabaseRead(
        table: "sleep_data",
        columns: "date,total_sleep_minutes,deep_sleep_minutes,light_sleep_minutes,rem_sleep_minutes,awake_minutes,awakenings_count,source,sleep_start_time,sleep_end_time,tiredness_score,dream_vividness_score,exclude_from_insights",
        owner: "user_id", order: ["date"], since: "date")

    /// Stages are large, so they are loaded only for recent nights and for a night that is opened.
    public static let stages = DatabaseRead(
        table: "sleep_data", columns: "date,source,sleep_stages", owner: "user_id", order: ["date"], since: "date")

    public static let measures = DatabaseRead(
        table: "user_subjective_measures", columns: "id,slug,label,hint,left_label,right_label,sort_order,enabled,is_builtin",
        owner: "user_id", order: ["id"], since: nil)

    public static let scores = DatabaseRead(
        table: "subjective_score_entries", columns: "sleep_date,measure_id,score",
        owner: "user_id", order: ["sleep_date", "measure_id"], since: "sleep_date")
}
