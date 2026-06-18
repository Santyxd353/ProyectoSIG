# Diseno de Base de Datos SIG

Proyecto: Sistema SIG de monitoreo infantil para detectar salida de un nino de su area escolar.

## Objetivo

La base de datos debe guardar tutores, ninos, centros educativos, geocercas, dispositivos, ubicaciones capturadas y alertas. La validacion espacial se realiza en PostgreSQL/PostGIS usando puntos GPS y poligonos escolares.

## Tecnologia

- Motor: PostgreSQL
- Extension SIG: PostGIS
- Sistema de coordenadas: EPSG:4326 (latitud/longitud GPS)
- Analisis espacial principal: `ST_Covers(geofence.geom, location.geom)`

## Entidades Principales

```mermaid
erDiagram
    guardians ||--o{ child_guardians : supervisa
    children ||--o{ child_guardians : tiene
    children ||--o{ enrollments : inscrito
    educational_centers ||--o{ enrollments : recibe
    educational_centers ||--o{ geofences : define
    children ||--o{ devices : usa
    children ||--o{ location_events : genera
    devices ||--o{ location_events : envia
    geofences ||--o{ location_events : evalua
    location_events ||--o| alerts : dispara
    children ||--o{ alerts : recibe
    geofences ||--o{ alerts : referencia

    guardians {
        uuid id PK
        text full_name
        text phone
        text email
        timestamptz created_at
    }

    children {
        uuid id PK
        text full_name
        date birth_date
        text student_code
        timestamptz created_at
    }

    educational_centers {
        uuid id PK
        text name
        text address
        geometry point
        timestamptz created_at
    }

    geofences {
        uuid id PK
        uuid educational_center_id FK
        text name
        geometry polygon
        boolean active
        timestamptz created_at
    }

    enrollments {
        uuid id PK
        uuid child_id FK
        uuid educational_center_id FK
        boolean active
        date start_date
        date end_date
    }

    devices {
        uuid id PK
        uuid child_id FK
        text device_name
        text platform
        text push_token
        boolean active
    }

    location_events {
        bigint id PK
        uuid child_id FK
        uuid device_id FK
        uuid geofence_id FK
        geometry point
        numeric accuracy_m
        boolean inside_geofence
        text source
        timestamptz captured_at
        timestamptz received_at
    }

    alerts {
        uuid id PK
        uuid child_id FK
        bigint location_event_id FK
        uuid geofence_id FK
        text status
        text severity
        text message
        timestamptz created_at
        timestamptz acknowledged_at
        timestamptz resolved_at
    }
```

## Flujo SIG

1. El movil obtiene latitud, longitud, precision y fecha de captura.
2. La API envia esos datos a la funcion `record_child_location`.
3. PostGIS convierte lat/lon a punto `geometry(Point, 4326)`.
4. La BD busca la geocerca activa del centro educativo donde esta inscrito el nino.
5. La BD evalua si el punto esta dentro del poligono o sobre su borde.
6. Si esta fuera, se crea una alerta abierta.
7. Web y movil consultan `v_child_current_status` para mostrar estado actual.

## Reglas de Negocio

- Un nino puede tener varios tutores.
- Un nino puede tener varios dispositivos, pero solo los activos deben enviar ubicacion.
- Un centro educativo puede tener una o mas geocercas, aunque el MVP usa una geocerca principal.
- Una ubicacion siempre queda guardada, aunque este dentro del area.
- Una alerta se crea cuando `inside_geofence = false` y no existe otra alerta abierta para el mismo nino.
- La alerta queda abierta hasta que un tutor o administrador la atienda.
- No se guardan datos sensibles innecesarios; el sistema usa identificadores y datos minimos.

## Consulta Espacial Principal

```sql
ST_Covers(geofence.geom, child_location.geom)
```

Uso:
- `true`: nino dentro del area permitida o exactamente sobre el borde.
- `false`: nino fuera del area, se dispara alerta.

## Vista de Estado Actual

La vista `v_child_current_status` devuelve una fila por nino con:

- nino
- centro educativo
- ultima ubicacion
- latitud
- longitud
- si esta dentro o fuera
- fecha de captura
- alerta abierta asociada

Esta vista es el punto de lectura recomendado para la web y el movil.

## Contrato Para Mobile

Mobile debe enviar:

```json
{
  "child_id": "uuid-del-nino",
  "device_id": "uuid-del-dispositivo",
  "latitude": -17.7833,
  "longitude": -63.1821,
  "accuracy_m": 12.5,
  "captured_at": "2026-06-17T21:30:00-04:00",
  "source": "gps"
}
```

La API debe responder:

```json
{
  "location_event_id": 1001,
  "inside_geofence": false,
  "alert_created": true,
  "message": "Alerta: el nino esta fuera del area escolar."
}
```

## Datos Demo

La migracion incluye:

- Un centro educativo demo en Santa Cruz de la Sierra.
- Una geocerca rectangular demo.
- Un nino demo.
- Un tutor demo.
- Un dispositivo demo.

Estos datos sirven para probar web, movil y API sin datos reales de menores.
