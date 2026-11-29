-- =====================================================================
-- 04_funciones.sql  -  Lógica de negocio en PostgreSQL/PostGIS
-- Todas las funciones reciben/entregan coordenadas en WGS84 (lon, lat)
-- y GeoJSON, para que la API Flask y Leaflet las usen directamente.
-- Los filtros p_desde / p_hasta son opcionales (NULL = sin filtro).
-- =====================================================================

-- ---------------------------------------------------------------------
-- Vista para GeoServer (capa temática de reportes)
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_reporte AS
SELECT r.id, c.nombre AS categoria, r.tipo_activo, r.severidad, r.estado,
       r.metodo_ingreso, r.barrio, r.circuito, r.descripcion,
       u.nombre AS usuario, r.created_at, r.geom
FROM reporte r
JOIN categoria_reporte c ON c.id = r.categoria_id
JOIN usuario u ON u.id = r.usuario_id;

-- ---------------------------------------------------------------------
-- ROL USUARIO: ingreso de datos
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_crear_reporte(
    p_usuario     integer,
    p_categoria   integer,
    p_severidad   smallint,
    p_descripcion text,
    p_metodo      text,
    p_lon         double precision,
    p_lat         double precision,
    p_direccion   text    DEFAULT NULL,
    p_foto        text    DEFAULT NULL,
    p_activo_id   integer DEFAULT NULL)
RETURNS integer AS $$
DECLARE
    v_geom geometry;
    v_tipo text;
    v_id   integer;
BEGIN
    v_geom := ST_Transform(ST_SetSRID(ST_MakePoint(p_lon, p_lat), 4326), 3116);

    IF NOT EXISTS (SELECT 1 FROM comuna
                   WHERE upper(nombre) = 'SANTA CRUZ' AND ST_Contains(geom, v_geom)) THEN
        RAISE EXCEPTION 'La ubicación está fuera de la comuna Santa Cruz';
    END IF;

    SELECT tipo_activo INTO v_tipo FROM categoria_reporte WHERE id = p_categoria;
    IF v_tipo IS NULL THEN
        RAISE EXCEPTION 'Categoría inexistente: %', p_categoria;
    END IF;

    INSERT INTO reporte (usuario_id, categoria_id, severidad, descripcion, metodo_ingreso,
                         direccion_texto, foto_url, tipo_activo, activo_id, geom)
    VALUES (p_usuario, p_categoria, p_severidad, p_descripcion, p_metodo,
            p_direccion, p_foto, v_tipo, p_activo_id, v_geom)
    RETURNING id INTO v_id;

    RETURN v_id;
END;
$$ LANGUAGE plpgsql;

-- ---------------------------------------------------------------------
-- Consulta de reportes como GeoJSON (mapa temático, calor y clúster)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_reportes_geojson(
    p_desde date DEFAULT NULL, p_hasta date DEFAULT NULL,
    p_categoria integer DEFAULT NULL, p_estado text DEFAULT NULL,
    p_barrio text DEFAULT NULL, p_usuario integer DEFAULT NULL)
RETURNS json AS $$
    SELECT json_build_object(
        'type', 'FeatureCollection',
        'features', COALESCE(json_agg(json_build_object(
            'type', 'Feature',
            'geometry', ST_AsGeoJSON(ST_Transform(r.geom, 4326))::json,
            'properties', json_build_object(
                'id', r.id, 'categoria', c.nombre, 'categoria_id', r.categoria_id,
                'severidad', r.severidad, 'estado', r.estado, 'barrio', r.barrio,
                'circuito', r.circuito, 'metodo', r.metodo_ingreso,
                'descripcion', r.descripcion, 'fecha', r.created_at,
                'tipo_activo', r.tipo_activo, 'activo_id', r.activo_id))
        ), '[]'::json))
    FROM reporte r JOIN categoria_reporte c ON c.id = r.categoria_id
    WHERE (p_desde     IS NULL OR r.created_at >= p_desde)
      AND (p_hasta     IS NULL OR r.created_at <  p_hasta + 1)
      AND (p_categoria IS NULL OR r.categoria_id = p_categoria)
      AND (p_estado    IS NULL OR r.estado = p_estado)
      AND (p_barrio    IS NULL OR r.barrio = p_barrio)
      AND (p_usuario   IS NULL OR r.usuario_id = p_usuario);
$$ LANGUAGE sql STABLE;

-- ---------------------------------------------------------------------
-- Estadísticas (tablas y gráficos)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_stats_por_categoria(
    p_desde date DEFAULT NULL, p_hasta date DEFAULT NULL)
RETURNS TABLE (categoria text, total bigint, abiertos bigint, resueltos bigint) AS $$
    SELECT c.nombre, count(r.id),
           count(r.id) FILTER (WHERE r.estado IN ('RECIBIDO','EN_REVISION','ASIGNADO')),
           count(r.id) FILTER (WHERE r.estado = 'RESUELTO')
    FROM categoria_reporte c
    LEFT JOIN reporte r ON r.categoria_id = c.id
         AND (p_desde IS NULL OR r.created_at >= p_desde)
         AND (p_hasta IS NULL OR r.created_at <  p_hasta + 1)
    GROUP BY c.id, c.nombre ORDER BY 2 DESC, 1;
$$ LANGUAGE sql STABLE;

CREATE OR REPLACE FUNCTION fn_stats_por_estado(
    p_desde date DEFAULT NULL, p_hasta date DEFAULT NULL)
RETURNS TABLE (estado text, total bigint) AS $$
    SELECT r.estado, count(*) FROM reporte r
    WHERE (p_desde IS NULL OR r.created_at >= p_desde)
      AND (p_hasta IS NULL OR r.created_at <  p_hasta + 1)
    GROUP BY r.estado ORDER BY 2 DESC;
$$ LANGUAGE sql STABLE;

CREATE OR REPLACE FUNCTION fn_stats_categoria_barrio(
    p_desde date DEFAULT NULL, p_hasta date DEFAULT NULL)
RETURNS TABLE (barrio text, categoria text, total bigint) AS $$
    SELECT COALESCE(r.barrio, 'SIN BARRIO'), c.nombre, count(*)
    FROM reporte r JOIN categoria_reporte c ON c.id = r.categoria_id
    WHERE (p_desde IS NULL OR r.created_at >= p_desde)
      AND (p_hasta IS NULL OR r.created_at <  p_hasta + 1)
    GROUP BY 1, 2 ORDER BY 1, 3 DESC;
$$ LANGUAGE sql STABLE;

-- Tendencia en el tiempo (p_periodo: 'day' | 'week' | 'month')
CREATE OR REPLACE FUNCTION fn_tendencia(
    p_desde date DEFAULT NULL, p_hasta date DEFAULT NULL,
    p_periodo text DEFAULT 'week', p_categoria integer DEFAULT NULL)
RETURNS TABLE (periodo date, categoria text, total bigint) AS $$
    SELECT date_trunc(p_periodo, r.created_at)::date, c.nombre, count(*)
    FROM reporte r JOIN categoria_reporte c ON c.id = r.categoria_id
    WHERE (p_desde     IS NULL OR r.created_at >= p_desde)
      AND (p_hasta     IS NULL OR r.created_at <  p_hasta + 1)
      AND (p_categoria IS NULL OR r.categoria_id = p_categoria)
    GROUP BY 1, 2 ORDER BY 1, 2;
$$ LANGUAGE sql STABLE;

-- ---------------------------------------------------------------------
-- ROL ADMINISTRADOR
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_usuarios_activos(
    p_limite integer DEFAULT 10, p_desde date DEFAULT NULL, p_hasta date DEFAULT NULL)
RETURNS TABLE (usuario_id integer, nombre text, email text,
               total_reportes bigint, resueltos bigint, ultimo_reporte timestamp) AS $$
    SELECT u.id, u.nombre, u.email, count(r.id),
           count(r.id) FILTER (WHERE r.estado = 'RESUELTO'), max(r.created_at)
    FROM usuario u JOIN reporte r ON r.usuario_id = u.id
    WHERE (p_desde IS NULL OR r.created_at >= p_desde)
      AND (p_hasta IS NULL OR r.created_at <  p_hasta + 1)
    GROUP BY u.id, u.nombre, u.email
    ORDER BY 4 DESC, 6 DESC LIMIT p_limite;
$$ LANGUAGE sql STABLE;

-- Clustering espacial DBSCAN: p_eps en metros, p_minpts = mínimo de reportes
CREATE OR REPLACE FUNCTION fn_clusters(
    p_eps numeric DEFAULT 100, p_minpts integer DEFAULT 3,
    p_desde date DEFAULT NULL, p_hasta date DEFAULT NULL)
RETURNS TABLE (cluster_id integer, total bigint,
               lon double precision, lat double precision, area json) AS $$
    WITH pts AS (
        SELECT r.geom,
               ST_ClusterDBSCAN(r.geom, eps := p_eps::float8, minpoints := p_minpts) OVER () AS cid
        FROM reporte r
        WHERE (p_desde IS NULL OR r.created_at >= p_desde)
          AND (p_hasta IS NULL OR r.created_at <  p_hasta + 1)
    )
    SELECT cid, count(*),
           ST_X(ST_Transform(ST_Centroid(ST_Collect(geom)), 4326)),
           ST_Y(ST_Transform(ST_Centroid(ST_Collect(geom)), 4326)),
           ST_AsGeoJSON(ST_Transform(ST_Buffer(ST_ConvexHull(ST_Collect(geom)), 15), 4326))::json
    FROM pts WHERE cid IS NOT NULL
    GROUP BY cid ORDER BY 2 DESC;
$$ LANGUAGE sql STABLE;

-- Densidad por celdas hexagonales (p_lado en metros)
CREATE OR REPLACE FUNCTION fn_densidad_hex(
    p_lado numeric DEFAULT 100, p_desde date DEFAULT NULL, p_hasta date DEFAULT NULL)
RETURNS TABLE (hex_id bigint, total bigint, geom json) AS $$
    WITH h AS (
        SELECT (ST_HexagonGrid(p_lado::float8, c.geom)).geom AS hgeom
        FROM comuna c WHERE upper(c.nombre) = 'SANTA CRUZ'
    )
    SELECT row_number() OVER (ORDER BY count(r.id) DESC)::bigint, count(r.id),
           ST_AsGeoJSON(ST_Transform(h.hgeom, 4326))::json
    FROM h JOIN reporte r ON ST_Intersects(h.hgeom, r.geom)
         AND (p_desde IS NULL OR r.created_at >= p_desde)
         AND (p_hasta IS NULL OR r.created_at <  p_hasta + 1)
    GROUP BY h.hgeom;
$$ LANGUAGE sql STABLE;

-- Área de influencia: unión de buffers de radio p_radio (metros) alrededor de los reportes
CREATE OR REPLACE FUNCTION fn_area_influencia(
    p_radio numeric DEFAULT 100, p_desde date DEFAULT NULL, p_hasta date DEFAULT NULL)
RETURNS TABLE (total_reportes bigint, area_m2 numeric, geom json) AS $$
    WITH f AS (
        SELECT r.geom FROM reporte r
        WHERE (p_desde IS NULL OR r.created_at >= p_desde)
          AND (p_hasta IS NULL OR r.created_at <  p_hasta + 1)
    ), u AS (SELECT ST_Union(ST_Buffer(geom, p_radio::float8)) AS g, count(*) AS n FROM f)
    SELECT n, round(ST_Area(g)::numeric, 0),
           ST_AsGeoJSON(ST_Transform(g, 4326))::json
    FROM u WHERE g IS NOT NULL;
$$ LANGUAGE sql STABLE;

-- Cambiar estado (queda en la bitácora con el admin y una nota)
CREATE OR REPLACE FUNCTION fn_cambiar_estado(
    p_id integer, p_estado text, p_admin integer, p_nota text DEFAULT NULL)
RETURNS void AS $$
DECLARE v_actual text;
BEGIN
    SELECT estado INTO v_actual FROM reporte WHERE id = p_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Reporte % no existe', p_id; END IF;
    IF v_actual = p_estado THEN
        RAISE EXCEPTION 'El reporte % ya está en estado %', p_id, p_estado;
    END IF;
    PERFORM set_config('app.user_id', p_admin::text, true);
    UPDATE reporte SET estado = p_estado WHERE id = p_id;
    UPDATE reporte_historial SET nota = p_nota
    WHERE id = (SELECT max(id) FROM reporte_historial WHERE reporte_id = p_id);
END;
$$ LANGUAGE plpgsql;

-- Reubicar un reporte (el trigger recalcula barrio, circuito y activo)
CREATE OR REPLACE FUNCTION fn_mover_reporte(
    p_id integer, p_lon double precision, p_lat double precision)
RETURNS void AS $$
DECLARE v_geom geometry;
BEGIN
    v_geom := ST_Transform(ST_SetSRID(ST_MakePoint(p_lon, p_lat), 4326), 3116);
    IF NOT EXISTS (SELECT 1 FROM comuna
                   WHERE upper(nombre) = 'SANTA CRUZ' AND ST_Contains(geom, v_geom)) THEN
        RAISE EXCEPTION 'La nueva ubicación está fuera de la comuna Santa Cruz';
    END IF;
    UPDATE reporte SET geom = v_geom WHERE id = p_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Reporte % no existe', p_id; END IF;
END;
$$ LANGUAGE plpgsql;

-- Eliminar reportes de un periodo (devuelve cuántos borró)
CREATE OR REPLACE FUNCTION fn_eliminar_reportes_rango(p_desde date, p_hasta date)
RETURNS integer AS $$
DECLARE v_n integer;
BEGIN
    IF p_desde IS NULL OR p_hasta IS NULL OR p_desde > p_hasta THEN
        RAISE EXCEPTION 'Rango de fechas inválido';
    END IF;
    DELETE FROM reporte WHERE created_at >= p_desde AND created_at < p_hasta + 1;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN v_n;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_eliminar_reporte(p_id integer) RETURNS boolean AS $$
BEGIN
    DELETE FROM reporte WHERE id = p_id;
    RETURN FOUND;
END;
$$ LANGUAGE plpgsql;
