SELECT * FROM record_child_location(
    '22222222-2222-2222-2222-222222222222',
    '55555555-5555-5555-5555-555555555555',
    -17.783300,
    -63.182100,
    10,
    now(),
    'gps'
);

SELECT * FROM record_child_location(
    '22222222-2222-2222-2222-222222222222',
    '55555555-5555-5555-5555-555555555555',
    -17.790000,
    -63.190000,
    10,
    now(),
    'gps'
);

SELECT
    child_name,
    educational_center_name,
    location_status,
    inside_geofence,
    alert_status,
    alert_message
FROM v_child_current_status;

