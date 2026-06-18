CREATE EXTENSION IF NOT EXISTS postgis;
CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TABLE guardians (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    full_name text NOT NULL,
    phone text,
    email text UNIQUE,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE children (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    full_name text NOT NULL,
    birth_date date,
    student_code text UNIQUE,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE child_guardians (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    child_id uuid NOT NULL REFERENCES children(id) ON DELETE CASCADE,
    guardian_id uuid NOT NULL REFERENCES guardians(id) ON DELETE CASCADE,
    relationship text NOT NULL DEFAULT 'tutor',
    active boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT uq_child_guardian UNIQUE (child_id, guardian_id)
);

CREATE TABLE educational_centers (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    name text NOT NULL,
    address text,
    reference_point geometry(Point, 4326),
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE geofences (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    educational_center_id uuid NOT NULL REFERENCES educational_centers(id) ON DELETE CASCADE,
    name text NOT NULL,
    geom geometry(Polygon, 4326) NOT NULL,
    active boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT geofences_geom_valid CHECK (ST_IsValid(geom))
);

CREATE TABLE enrollments (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    child_id uuid NOT NULL REFERENCES children(id) ON DELETE CASCADE,
    educational_center_id uuid NOT NULL REFERENCES educational_centers(id) ON DELETE CASCADE,
    active boolean NOT NULL DEFAULT true,
    start_date date NOT NULL DEFAULT CURRENT_DATE,
    end_date date,
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT enrollment_dates_valid CHECK (end_date IS NULL OR end_date >= start_date)
);

CREATE TABLE devices (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    child_id uuid NOT NULL REFERENCES children(id) ON DELETE CASCADE,
    device_name text NOT NULL,
    platform text NOT NULL CHECK (platform IN ('android', 'ios', 'web', 'unknown')),
    push_token text,
    active boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE location_events (
    id bigserial PRIMARY KEY,
    child_id uuid NOT NULL REFERENCES children(id) ON DELETE CASCADE,
    device_id uuid REFERENCES devices(id) ON DELETE SET NULL,
    geofence_id uuid REFERENCES geofences(id) ON DELETE SET NULL,
    geom geometry(Point, 4326) NOT NULL,
    accuracy_m numeric(8, 2),
    inside_geofence boolean NOT NULL,
    source text NOT NULL DEFAULT 'gps' CHECK (source IN ('gps', 'manual_test', 'simulated')),
    captured_at timestamptz NOT NULL,
    received_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT location_accuracy_valid CHECK (accuracy_m IS NULL OR accuracy_m >= 0)
);

CREATE TABLE alerts (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    child_id uuid NOT NULL REFERENCES children(id) ON DELETE CASCADE,
    location_event_id bigint NOT NULL REFERENCES location_events(id) ON DELETE CASCADE,
    geofence_id uuid REFERENCES geofences(id) ON DELETE SET NULL,
    status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'acknowledged', 'resolved')),
    severity text NOT NULL DEFAULT 'high' CHECK (severity IN ('low', 'medium', 'high')),
    message text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    acknowledged_at timestamptz,
    resolved_at timestamptz,
    CONSTRAINT alert_resolution_valid CHECK (
        resolved_at IS NULL OR acknowledged_at IS NULL OR resolved_at >= acknowledged_at
    )
);

CREATE INDEX idx_educational_centers_reference_point
    ON educational_centers USING gist (reference_point);

CREATE INDEX idx_geofences_geom
    ON geofences USING gist (geom);

CREATE INDEX idx_location_events_geom
    ON location_events USING gist (geom);

CREATE INDEX idx_location_events_child_captured
    ON location_events (child_id, captured_at DESC);

CREATE INDEX idx_alerts_child_status
    ON alerts (child_id, status, created_at DESC);

CREATE UNIQUE INDEX uq_alerts_one_open_per_child
    ON alerts (child_id)
    WHERE status = 'open';

CREATE OR REPLACE FUNCTION record_child_location(
    p_child_id uuid,
    p_device_id uuid,
    p_latitude double precision,
    p_longitude double precision,
    p_accuracy_m numeric DEFAULT NULL,
    p_captured_at timestamptz DEFAULT now(),
    p_source text DEFAULT 'gps'
)
RETURNS TABLE (
    location_event_id bigint,
    inside_geofence boolean,
    alert_created boolean,
    message text
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_point geometry(Point, 4326);
    v_geofence_id uuid;
    v_inside boolean;
    v_location_event_id bigint;
    v_alert_created boolean := false;
    v_message text;
BEGIN
    IF p_latitude < -90 OR p_latitude > 90 THEN
        RAISE EXCEPTION 'latitude out of range: %', p_latitude;
    END IF;

    IF p_longitude < -180 OR p_longitude > 180 THEN
        RAISE EXCEPTION 'longitude out of range: %', p_longitude;
    END IF;

    v_point := ST_SetSRID(ST_MakePoint(p_longitude, p_latitude), 4326);

    SELECT gf.id, ST_Covers(gf.geom, v_point)
    INTO v_geofence_id, v_inside
    FROM enrollments e
    JOIN geofences gf ON gf.educational_center_id = e.educational_center_id
    WHERE e.child_id = p_child_id
      AND e.active = true
      AND gf.active = true
      AND (e.end_date IS NULL OR e.end_date >= CURRENT_DATE)
    ORDER BY e.start_date DESC, gf.created_at DESC
    LIMIT 1;

    IF v_geofence_id IS NULL THEN
        RAISE EXCEPTION 'active geofence not found for child %', p_child_id;
    END IF;

    INSERT INTO location_events (
        child_id,
        device_id,
        geofence_id,
        geom,
        accuracy_m,
        inside_geofence,
        source,
        captured_at
    )
    VALUES (
        p_child_id,
        p_device_id,
        v_geofence_id,
        v_point,
        p_accuracy_m,
        v_inside,
        p_source,
        p_captured_at
    )
    RETURNING id INTO v_location_event_id;

    IF v_inside = false THEN
        IF NOT EXISTS (
            SELECT 1
            FROM alerts
            WHERE child_id = p_child_id
              AND status = 'open'
        ) THEN
            INSERT INTO alerts (
                child_id,
                location_event_id,
                geofence_id,
                severity,
                message
            )
            VALUES (
                p_child_id,
                v_location_event_id,
                v_geofence_id,
                'high',
                'Alerta: el nino esta fuera del area escolar.'
            );

            v_alert_created := true;
        END IF;

        v_message := 'Alerta: el nino esta fuera del area escolar.';
    ELSE
        v_message := 'Normal: el nino esta dentro del area escolar.';
    END IF;

    RETURN QUERY SELECT v_location_event_id, v_inside, v_alert_created, v_message;
END;
$$;

CREATE OR REPLACE VIEW v_child_current_status AS
WITH latest_location AS (
    SELECT DISTINCT ON (le.child_id)
        le.id AS location_event_id,
        le.child_id,
        le.device_id,
        le.geofence_id,
        le.geom,
        le.accuracy_m,
        le.inside_geofence,
        le.source,
        le.captured_at,
        le.received_at
    FROM location_events le
    ORDER BY le.child_id, le.captured_at DESC, le.id DESC
),
open_alert AS (
    SELECT DISTINCT ON (a.child_id)
        a.id AS alert_id,
        a.child_id,
        a.status AS alert_status,
        a.severity,
        a.message AS alert_message,
        a.created_at AS alert_created_at
    FROM alerts a
    WHERE a.status = 'open'
    ORDER BY a.child_id, a.created_at DESC
)
SELECT
    c.id AS child_id,
    c.full_name AS child_name,
    ec.id AS educational_center_id,
    ec.name AS educational_center_name,
    ll.location_event_id,
    ll.device_id,
    ll.geofence_id,
    ST_Y(ll.geom) AS latitude,
    ST_X(ll.geom) AS longitude,
    ll.accuracy_m,
    ll.inside_geofence,
    CASE
        WHEN ll.location_event_id IS NULL THEN 'NO_LOCATION'
        WHEN ll.inside_geofence THEN 'INSIDE'
        ELSE 'OUTSIDE'
    END AS location_status,
    ll.source,
    ll.captured_at,
    ll.received_at,
    oa.alert_id,
    oa.alert_status,
    oa.severity AS alert_severity,
    oa.alert_message,
    oa.alert_created_at
FROM children c
LEFT JOIN enrollments e
    ON e.child_id = c.id
   AND e.active = true
   AND (e.end_date IS NULL OR e.end_date >= CURRENT_DATE)
LEFT JOIN educational_centers ec
    ON ec.id = e.educational_center_id
LEFT JOIN latest_location ll
    ON ll.child_id = c.id
LEFT JOIN open_alert oa
    ON oa.child_id = c.id;

INSERT INTO guardians (id, full_name, phone, email)
VALUES (
    '11111111-1111-1111-1111-111111111111',
    'Tutor Demo',
    '+59170000000',
    'tutor.demo@example.com'
);

INSERT INTO children (id, full_name, birth_date, student_code)
VALUES (
    '22222222-2222-2222-2222-222222222222',
    'Nino Demo',
    '2020-05-10',
    'KINDER-001'
);

INSERT INTO child_guardians (child_id, guardian_id, relationship)
VALUES (
    '22222222-2222-2222-2222-222222222222',
    '11111111-1111-1111-1111-111111111111',
    'madre/tutor'
);

INSERT INTO educational_centers (id, name, address, reference_point)
VALUES (
    '33333333-3333-3333-3333-333333333333',
    'Kinder Demo Santa Cruz',
    'Santa Cruz de la Sierra, Bolivia',
    ST_SetSRID(ST_MakePoint(-63.182100, -17.783300), 4326)
);

INSERT INTO geofences (id, educational_center_id, name, geom)
VALUES (
    '44444444-4444-4444-4444-444444444444',
    '33333333-3333-3333-3333-333333333333',
    'Geocerca principal Kinder Demo',
    ST_SetSRID(ST_GeomFromText('POLYGON((-63.183000 -17.784000, -63.181200 -17.784000, -63.181200 -17.782600, -63.183000 -17.782600, -63.183000 -17.784000))'), 4326)
);

INSERT INTO enrollments (child_id, educational_center_id, start_date)
VALUES (
    '22222222-2222-2222-2222-222222222222',
    '33333333-3333-3333-3333-333333333333',
    CURRENT_DATE
);

INSERT INTO devices (id, child_id, device_name, platform, active)
VALUES (
    '55555555-5555-5555-5555-555555555555',
    '22222222-2222-2222-2222-222222222222',
    'Celular Demo',
    'android',
    true
);
