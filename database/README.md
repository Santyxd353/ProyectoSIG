# Base de Datos SIG

Esta carpeta contiene el diseno inicial de la base PostgreSQL/PostGIS.

## Archivos

- `init/001_schema.sql`: tablas, indices, funcion espacial, vista de estado y datos demo.
- `tests/smoke.sql`: prueba manual de ubicacion dentro/fuera.
- `../docs/database-design.md`: explicacion del modelo, entidades y contrato para mobile/web.

## Levantar BD Local

```bash
docker compose up -d
```

## Ejecutar Prueba

```bash
docker exec -i proyecto_sig_postgis psql -U sig_user -d proyecto_sig < tests/smoke.sql
```

## Funcion Principal

`record_child_location(...)` recibe una ubicacion GPS y devuelve si el nino esta dentro o fuera de la geocerca.

Ejemplo dentro del area:

```sql
SELECT * FROM record_child_location(
    '22222222-2222-2222-2222-222222222222',
    '55555555-5555-5555-5555-555555555555',
    -17.783300,
    -63.182100,
    10,
    now(),
    'gps'
);
```

Ejemplo fuera del area:

```sql
SELECT * FROM record_child_location(
    '22222222-2222-2222-2222-222222222222',
    '55555555-5555-5555-5555-555555555555',
    -17.790000,
    -63.190000,
    10,
    now(),
    'gps'
);
```

## Consulta Para Web y Mobile

```sql
SELECT * FROM v_child_current_status;
```

## Resultado Esperado

- `location_status = INSIDE`: estado normal.
- `location_status = OUTSIDE`: alerta activa.
- `location_status = NO_LOCATION`: aun no se recibio ubicacion.
