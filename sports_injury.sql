
-- (Optional) Drop the DB if it already exists
DROP DATABASE IF EXISTS sports_injury;

-- Create fresh database
CREATE DATABASE sports_injury;
USE sports_injury;


/* ============================================================
   1. CORE TABLES
   ============================================================ */

-- 1.1 Athletes table
CREATE TABLE athletes (
    athlete_id      INT AUTO_INCREMENT PRIMARY KEY,
    external_id     VARCHAR(64),       -- ID from original system, if any
    sex             CHAR(1),
    birth_date      DATE,
    position        VARCHAR(50),
    team            VARCHAR(100),
    INDEX idx_team (team),
    INDEX idx_position (position)
);

INSERT INTO athletes (external_id, sex, birth_date, position, team)
VALUES
  ('A001', 'M', '2000-05-10', 'Forward',   'Boston Celtics'),
  ('A002', 'F', '1999-08-22', 'Defender',  'Chelsea'),
  ('A003', 'M', '2001-01-15', 'Midfielder','Barcelona');
SELECT * FROM athletes;

-- 1.2 Daily monitoring / training load table
CREATE TABLE daily_monitoring (
    monitoring_id   BIGINT AUTO_INCREMENT PRIMARY KEY,
    athlete_id      INT NOT NULL,
    session_date    DATE NOT NULL,
    rpe             DECIMAL(5,2),      -- subjective intensity (e.g., 1–10)
    duration_min    DECIMAL(6,2),      -- session duration in minutes
    sleep_hours     DECIMAL(4,2),      -- hours slept last night
    soreness_score  DECIMAL(4,2),      -- e.g., 1–10
    CONSTRAINT fk_dm_athlete
        FOREIGN KEY (athlete_id) REFERENCES athletes(athlete_id),
    INDEX idx_dm_athlete_date (athlete_id, session_date)
);

INSERT INTO daily_monitoring
  (athlete_id, session_date, rpe, duration_min, sleep_hours, soreness_score)
VALUES
  -- Athlete 1 (A001, Forward, Boston Celtics)
  (1, '2025-03-01', 6, 60, 7.5, 3),
  (1, '2025-03-02', 7, 75, 7.0, 4),
  (1, '2025-03-03', 5, 50, 8.0, 2),
  (1, '2025-03-04', 8, 80, 6.5, 5),
  (1, '2025-03-05', 7, 70, 7.0, 4),
  (1, '2025-03-06', 6, 55, 7.5, 3),
  (1, '2025-03-07', 5, 45, 8.0, 2),

  -- Athlete 2 (A002, Defender, Chelsea)
  (2, '2025-03-01', 5, 45, 6.5, 2),
  (2, '2025-03-02', 6, 60, 6.0, 3),
  (2, '2025-03-03', 7, 75, 6.5, 4),
  (2, '2025-03-04', 8, 85, 6.0, 5),
  (2, '2025-03-05', 6, 65, 6.5, 3),
  (2, '2025-03-06', 5, 50, 7.0, 2),
  (2, '2025-03-07', 7, 80, 6.0, 4),

  -- Athlete 3 (A003, Midfielder, Barcelona)
  (3, '2025-03-01', 4, 40, 8.0, 1),
  (3, '2025-03-02', 5, 50, 7.5, 2),
  (3, '2025-03-03', 6, 60, 7.0, 3),
  (3, '2025-03-04', 7, 70, 6.5, 4),
  (3, '2025-03-05', 6, 65, 7.0, 3),
  (3, '2025-03-06', 5, 55, 7.5, 2),
  (3, '2025-03-07', 7, 75, 6.5, 4);

SELECT * FROM daily_monitoring
ORDER BY athlete_id, session_date;

-- 1.3 Injury events table
CREATE TABLE injury_events (
    injury_id       BIGINT AUTO_INCREMENT PRIMARY KEY,
    athlete_id      INT NOT NULL,
    injury_date     DATE NOT NULL,
    injury_type     VARCHAR(100),
    severity        VARCHAR(50),       -- e.g. 'Minor', 'Moderate', 'Severe'
    return_date     DATE,
    CONSTRAINT fk_inj_athlete
        FOREIGN KEY (athlete_id) REFERENCES athletes(athlete_id),
    INDEX idx_inj_athlete_date (athlete_id, injury_date)
);

INSERT INTO injury_events
  (athlete_id, injury_date, injury_type, severity, return_date)
VALUES
  (1, '2025-03-05', 'Hamstring strain', 'Moderate', '2025-03-12'),
  (2, '2025-03-03', 'Ankle sprain',     'Minor',    '2025-03-08'),
  (3, '2025-03-10', 'Groin strain',     'Moderate', '2025-03-20');

SELECT * FROM injury_events
ORDER BY athlete_id, injury_date;

-- 1.4 Features (derived) table
CREATE TABLE features_daily (
    feature_id              BIGINT AUTO_INCREMENT PRIMARY KEY,
    athlete_id              INT NOT NULL,
    feature_date            DATE NOT NULL,

    -- workload features
    load_today              DECIMAL(10,2),
    load_7d_avg             DECIMAL(10,2),
    load_28d_avg            DECIMAL(10,2),
    acwr_7_28               DECIMAL(10,3),      -- Acute:Chronic Workload Ratio

    -- wellness / domain-specific features
    sleep_7d_avg            DECIMAL(5,2),
    soreness_7d_avg         DECIMAL(5,2),
    days_since_last_injury  INT,

    -- label: injury in next 7 days (for re-injury prediction)
    reinjury_flag_7d        TINYINT(1),

    CONSTRAINT fk_fd_athlete
        FOREIGN KEY (athlete_id) REFERENCES athletes(athlete_id),

    UNIQUE KEY uk_athlete_date (athlete_id, feature_date),
    INDEX idx_fd_label (reinjury_flag_7d)
);


/* ============================================================
   3. POPULATE FEATURES TABLE (FIRST PASS)
   ============================================================ */

-- 3.1 Compute daily load + rolling averages (7d, 28d) using window functions
--     and insert into features_daily.

INSERT INTO features_daily (
    athlete_id,
    feature_date,
    load_today,
    load_7d_avg,
    load_28d_avg,
    acwr_7_28
)
SELECT
    athlete_id,
    session_date AS feature_date,
    load_today,
    load_7d_avg,
    load_28d_avg,
    CASE
        WHEN load_28d_avg IS NULL OR load_28d_avg = 0 THEN NULL
        ELSE load_7d_avg / load_28d_avg
    END AS acwr_7_28
FROM (
    SELECT
        athlete_id,
        session_date,
        (rpe * duration_min) AS load_today,

        AVG(rpe * duration_min) OVER (
            PARTITION BY athlete_id
            ORDER BY session_date
            ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
        ) AS load_7d_avg,

        AVG(rpe * duration_min) OVER (
            PARTITION BY athlete_id
            ORDER BY session_date
            ROWS BETWEEN 27 PRECEDING AND CURRENT ROW
        ) AS load_28d_avg

    FROM daily_monitoring
) AS rolling;


-- 3.2  add 7-day average sleep and soreness
--     You can compute these via a temp CTE and then update features_daily.

WITH wellness AS (
    SELECT
        athlete_id,
        session_date,
        AVG(sleep_hours) OVER (
            PARTITION BY athlete_id
            ORDER BY session_date
            ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
        ) AS sleep_7d_avg,
        AVG(soreness_score) OVER (
            PARTITION BY athlete_id
            ORDER BY session_date
            ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
        ) AS soreness_7d_avg
    FROM daily_monitoring
)
UPDATE features_daily f
JOIN wellness w
  ON f.athlete_id = w.athlete_id
 AND f.feature_date = w.session_date
SET
    f.sleep_7d_avg    = w.sleep_7d_avg,
    f.soreness_7d_avg = w.soreness_7d_avg;


-- 3.3  days since last injury
--     For each feature_date, find most recent injury before that date.

UPDATE features_daily f
LEFT JOIN (
    SELECT
        f2.athlete_id,
        f2.feature_date,
        (
            SELECT DATEDIFF(f2.feature_date, ie.injury_date)
            FROM injury_events ie
            WHERE ie.athlete_id = f2.athlete_id
              AND ie.injury_date <= f2.feature_date
            ORDER BY ie.injury_date DESC
            LIMIT 1
        ) AS days_since_last_injury
    FROM features_daily f2
) AS t
  ON f.athlete_id = t.athlete_id
 AND f.feature_date = t.feature_date
SET f.days_since_last_injury = t.days_since_last_injury;


-- 3.4 LABEL: reinjury_flag_7d
--     1 if there is an injury in the next 7 days, else 0.

UPDATE features_daily f
JOIN (
    SELECT
        f2.athlete_id,
        f2.feature_date,
        CASE
            WHEN EXISTS (
                SELECT 1
                FROM injury_events ie
                WHERE ie.athlete_id = f2.athlete_id
                  AND ie.injury_date > f2.feature_date
                  AND ie.injury_date <= DATE_ADD(f2.feature_date, INTERVAL 7 DAY)
            )
            THEN 1 ELSE 0
        END AS reinjury_flag_7d
    FROM features_daily f2
) AS t
  ON f.athlete_id   = t.athlete_id
 AND f.feature_date = t.feature_date
SET f.reinjury_flag_7d = t.reinjury_flag_7d;


-- 3.5 ( sanity checks)

-- How many rows in each core table?
SELECT 'athletes' AS table_name, COUNT(*) AS n_rows FROM athletes
UNION ALL
SELECT 'daily_monitoring', COUNT(*) FROM daily_monitoring
UNION ALL
SELECT 'injury_events', COUNT(*) FROM injury_events
UNION ALL
SELECT 'features_daily', COUNT(*) FROM features_daily;

-- Quick look at the feature table
SELECT *
FROM features_daily
ORDER BY athlete_id, feature_date
LIMIT 20;

ALTER TABLE features_daily
DROP COLUMN strain_7d;

SELECT *
FROM features_daily
ORDER BY athlete_id, feature_date;

