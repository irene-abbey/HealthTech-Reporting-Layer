DROP SCHEMA practice CASCADE;

CREATE SCHEMA IF NOT EXISTS practice;


SET search_path TO practice;


CREATE TABLE IF NOT EXISTS staging_provider (provider_id integer PRIMARY KEY,
                                                                 full_name text, department_id integer);


INSERT INTO staging_provider (provider_id, full_name, department_id)
VALUES (1, 'Kwame Mensah', 101),
       (2, 'Akosua Owusu', 102),
       (3, 'Kofi Asante', 101),
       (4, 'Ama Boateng', 103),
       (5, 'Yaw Darko', 102);


CREATE TABLE IF NOT EXISTS dim_provider (provider_sk bigserial PRIMARY KEY,
                                                                           provider_id integer, full_name text, department_id integer, valid_from date, valid_to date, is_current boolean);
CREATE UNIQUE INDEX IF NOT EXISTS one_current_row_per_provider
    ON dim_provider (provider_id) WHERE is_current;

-- 1. expire the current row where the attribute has actually changed

UPDATE dim_provider d
SET valid_to = DATE '2026-01-01' - 1,
    is_current = false
FROM staging_provider s
WHERE d.provider_id = s.provider_id
    AND d.is_current
    AND d.department_id IS DISTINCT
    FROM s.department_id;

-- 2. insert the new version for those same providers

INSERT INTO dim_provider (provider_id, full_name, department_id, valid_from)
SELECT s.provider_id,
       s.full_name,
       s.department_id, DATE '2026-01-01'
FROM staging_provider s
LEFT JOIN dim_provider d ON d.provider_id = s.provider_id
AND d.is_current
WHERE d.provider_sk IS NULL;


SELECT *
FROM dim_provider;