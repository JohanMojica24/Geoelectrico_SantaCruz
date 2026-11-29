-- =====================================================================
-- PROYECTO FINAL - Geoinformación en la Web (2026-II)
-- Plataforma de reporte de fallas de alumbrado público y red eléctrica
-- Comuna 2 - Santa Cruz (Medellín)
-- Ejecutar en la VM sobre la BD:  geoelectrico
-- SRID de trabajo: 3116 (MAGNA-SIRGAS / Colombia Bogotá, metros)
-- =====================================================================

CREATE EXTENSION IF NOT EXISTS postgis;
CREATE EXTENSION IF NOT EXISTS pgcrypto;   -- opcional (hash de contraseñas)

-- ---------------------------------------------------------------------
-- 1. ACTIVOS DE LA RED (se cargan desde la GDB, ver 03_cargar_final.sql)
-- ---------------------------------------------------------------------
CREATE TABLE comuna (
    gid     serial PRIMARY KEY,
    codigo  varchar(3),
    nombre  text NOT NULL,
    geom    geometry(MultiPolygon, 3116) NOT NULL
);

CREATE TABLE poste (
    gid         serial PRIMARY KEY,
    codigo      text,
    altura      numeric,
    clase       text,
    material    text,
    tipo        text,
    uso         text,
    propietario text,
    estado      text,
    direccion   text,
    geom        geometry(Point, 3116) NOT NULL
);

CREATE TABLE luminaria (
    gid               serial PRIMARY KEY,
    numero_luminaria  text,
    potencia          numeric,
    tipo_fuente       text,          -- LED / SODIO
    fabricante        text,
    circuito_ap       text,
    localizacion      text,          -- EN POSTE / EN FACHADA
    estado            text,
    direccion         text,
    geom              geometry(Point, 3116) NOT NULL
);

CREATE TABLE transformador (
    gid                   serial PRIMARY KEY,
    nro_transformador     text,
    capacidad_kva         numeric,
    barrio                text,
    circuito              text,
    numero_fases          text,
    porcentaje_carga      integer,
    usuarios_con_contador integer,
    direccion             text,
    estado                text,
    geom                  geometry(Point, 3116) NOT NULL
);

CREATE TABLE red_baja (
    gid          serial PRIMARY KEY,
    tipo         text,          -- DISTRIBUCION / ALUMBRADO PUBLICO
    aislamiento  text,
    calibre      text,
    material     text,
    circuito     text,
    barrio       text,
    localizacion text,          -- AEREO / SUBTERRANEO / EN FACHADA
    numero_fases text,
    geom         geometry(MultiLineString, 3116) NOT NULL
);

CREATE TABLE red_media (
    gid          serial PRIMARY KEY,
    codigo       text,
    aislamiento  text,
    calibre      text,
    material     text,
    circuito     text,
    tension_kv   numeric,
    localizacion text,
    tipo_red     text,
    geom         geometry(MultiLineString, 3116) NOT NULL
);

CREATE INDEX idx_comuna_geom        ON comuna        USING GIST (geom);
CREATE INDEX idx_poste_geom         ON poste         USING GIST (geom);
CREATE INDEX idx_luminaria_geom     ON luminaria     USING GIST (geom);
CREATE INDEX idx_transformador_geom ON transformador USING GIST (geom);
CREATE INDEX idx_red_baja_geom      ON red_baja      USING GIST (geom);
CREATE INDEX idx_red_media_geom     ON red_media     USING GIST (geom);

-- ---------------------------------------------------------------------
-- 2. TABLAS DE LA APLICACIÓN
-- ---------------------------------------------------------------------
CREATE TABLE usuario (
    id             serial PRIMARY KEY,
    nombre         text NOT NULL,
    email          text NOT NULL UNIQUE,
    password_hash  text NOT NULL,
    rol            text NOT NULL DEFAULT 'USUARIO'
                   CHECK (rol IN ('USUARIO','ADMIN')),
    activo         boolean NOT NULL DEFAULT true,
    created_at     timestamp NOT NULL DEFAULT now()
);

CREATE TABLE categoria_reporte (
    id           serial PRIMARY KEY,
    nombre       text NOT NULL UNIQUE,
    tipo_activo  text NOT NULL
                 CHECK (tipo_activo IN ('LUMINARIA','POSTE','TRANSFORMADOR','RED','OTRO')),
    descripcion  text
);

CREATE TABLE reporte (
    id                serial PRIMARY KEY,
    usuario_id        integer NOT NULL REFERENCES usuario(id),
    categoria_id      integer NOT NULL REFERENCES categoria_reporte(id),
    descripcion       text,
    severidad         smallint NOT NULL DEFAULT 1 CHECK (severidad BETWEEN 1 AND 3), -- 1 baja, 2 media, 3 alta
    estado            text NOT NULL DEFAULT 'RECIBIDO'
                      CHECK (estado IN ('RECIBIDO','EN_REVISION','ASIGNADO','RESUELTO','RECHAZADO')),
    metodo_ingreso    text NOT NULL
                      CHECK (metodo_ingreso IN ('MAPA','GPS','DIRECCION','ACTIVO')),
    direccion_texto   text,
    foto_url          text,
    -- vínculo opcional con el activo real (lo calcula el trigger si no viene)
    tipo_activo       text,
    activo_id         integer,
    distancia_activo_m numeric,
    -- ubicación y campos derivados automáticamente por trigger
    geom              geometry(Point, 3116) NOT NULL,
    lat               double precision,
    lon               double precision,
    barrio            text,
    circuito          text,
    created_at        timestamp NOT NULL DEFAULT now(),
    updated_at        timestamp NOT NULL DEFAULT now()
);

CREATE TABLE reporte_historial (
    id               serial PRIMARY KEY,
    reporte_id       integer NOT NULL REFERENCES reporte(id) ON DELETE CASCADE,
    estado_anterior  text,
    estado_nuevo     text NOT NULL,
    admin_id         integer REFERENCES usuario(id),
    nota             text,
    fecha            timestamp NOT NULL DEFAULT now()
);

CREATE INDEX idx_reporte_geom      ON reporte USING GIST (geom);
CREATE INDEX idx_reporte_estado    ON reporte (estado);
CREATE INDEX idx_reporte_categoria ON reporte (categoria_id);
CREATE INDEX idx_reporte_fecha     ON reporte (created_at);
CREATE INDEX idx_reporte_usuario   ON reporte (usuario_id);

INSERT INTO categoria_reporte (nombre, tipo_activo, descripcion) VALUES
 ('Luminaria apagada',        'LUMINARIA',     'La luminaria no enciende en la noche'),
 ('Luminaria intermitente',   'LUMINARIA',     'Parpadea o enciende y apaga'),
 ('Luminaria encendida de día','LUMINARIA',    'Permanece encendida en horas de luz'),
 ('Poste dañado o inclinado', 'POSTE',         'Poste torcido, fisurado o en riesgo de caer'),
 ('Transformador con falla',  'TRANSFORMADOR', 'Ruido, fuga de aceite, recalentamiento'),
 ('Cable caído o suelto',     'RED',           'Conductor caído, roto o a baja altura'),
 ('Corte de energía',         'OTRO',          'Sin suministro en la zona');

-- ---------------------------------------------------------------------
-- 3. FUNCIONES Y TRIGGERS
-- ---------------------------------------------------------------------

-- 3.1 Activo más cercano de un tipo, dentro de un radio (metros)
CREATE OR REPLACE FUNCTION fn_activo_cercano(
    p_geom geometry, p_tipo text, p_radio numeric DEFAULT 30)
RETURNS TABLE (activo_id integer, distancia numeric) AS $$
BEGIN
    IF p_tipo = 'LUMINARIA' THEN
        RETURN QUERY SELECT l.gid, ST_Distance(l.geom, p_geom)::numeric
                     FROM luminaria l
                     WHERE ST_DWithin(l.geom, p_geom, p_radio)
                     ORDER BY l.geom <-> p_geom LIMIT 1;
    ELSIF p_tipo = 'POSTE' THEN
        RETURN QUERY SELECT p.gid, ST_Distance(p.geom, p_geom)::numeric
                     FROM poste p
                     WHERE ST_DWithin(p.geom, p_geom, p_radio)
                     ORDER BY p.geom <-> p_geom LIMIT 1;
    ELSIF p_tipo = 'TRANSFORMADOR' THEN
        RETURN QUERY SELECT t.gid, ST_Distance(t.geom, p_geom)::numeric
                     FROM transformador t
                     WHERE ST_DWithin(t.geom, p_geom, p_radio)
                     ORDER BY t.geom <-> p_geom LIMIT 1;
    END IF;
    RETURN;
END;
$$ LANGUAGE plpgsql STABLE;

-- 3.2 BEFORE INSERT/UPDATE en reporte: lat/lon, barrio, circuito y activo
CREATE OR REPLACE FUNCTION trg_reporte_before() RETURNS trigger AS $$
DECLARE
    v_tipo text;
    v_act  record;
    v_tr   record;
BEGIN
    NEW.updated_at := now();

    IF TG_OP = 'INSERT' OR NEW.geom IS DISTINCT FROM OLD.geom THEN
        NEW.lon := ST_X(ST_Transform(NEW.geom, 4326));
        NEW.lat := ST_Y(ST_Transform(NEW.geom, 4326));

        -- barrio y circuito heredados del transformador más cercano
        SELECT t.barrio, t.circuito INTO v_tr
        FROM transformador t
        ORDER BY t.geom <-> NEW.geom LIMIT 1;
        NEW.barrio   := v_tr.barrio;
        NEW.circuito := v_tr.circuito;

        -- snap al activo si el reporte no lo trae ya identificado
        IF NEW.activo_id IS NULL OR TG_OP = 'UPDATE' THEN
            SELECT c.tipo_activo INTO v_tipo
            FROM categoria_reporte c WHERE c.id = NEW.categoria_id;
            NEW.tipo_activo := v_tipo;
            NEW.activo_id := NULL;
            NEW.distancia_activo_m := NULL;
            IF v_tipo IN ('LUMINARIA','POSTE','TRANSFORMADOR') THEN
                SELECT * INTO v_act FROM fn_activo_cercano(NEW.geom, v_tipo, 30);
                NEW.activo_id := v_act.activo_id;
                NEW.distancia_activo_m := round(v_act.distancia, 1);
            END IF;
        END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER tg_reporte_before
BEFORE INSERT OR UPDATE ON reporte
FOR EACH ROW EXECUTE FUNCTION trg_reporte_before();

-- 3.3 AFTER INSERT/UPDATE: bitácora de cambios de estado
--     (la API puede hacer  SET LOCAL app.user_id = '<id admin>'  antes del UPDATE)
CREATE OR REPLACE FUNCTION trg_reporte_historial() RETURNS trigger AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO reporte_historial (reporte_id, estado_anterior, estado_nuevo)
        VALUES (NEW.id, NULL, NEW.estado);
    ELSIF NEW.estado IS DISTINCT FROM OLD.estado THEN
        INSERT INTO reporte_historial (reporte_id, estado_anterior, estado_nuevo, admin_id)
        VALUES (NEW.id, OLD.estado, NEW.estado,
                NULLIF(current_setting('app.user_id', true), '')::integer);
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER tg_reporte_historial
AFTER INSERT OR UPDATE ON reporte
FOR EACH ROW EXECUTE FUNCTION trg_reporte_historial();
