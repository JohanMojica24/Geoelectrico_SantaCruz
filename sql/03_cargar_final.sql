-- =====================================================================
-- Pasa de las tablas temporales stg_* (cargadas con ogr2ogr) a las
-- tablas finales del modelo. Solo deja lo que está en la comuna Santa
-- Cruz y en estado OPERACION.
-- =====================================================================
BEGIN;

INSERT INTO comuna (codigo, nombre, geom)
SELECT comuna, nombre, ST_Multi(ST_Force2D(geom))::geometry(MultiPolygon,3116)
FROM stg_comuna;

-- Todo se recorta contra la comuna Santa Cruz
CREATE TEMP TABLE sc AS
SELECT geom FROM comuna WHERE upper(nombre) = 'SANTA CRUZ';

INSERT INTO poste (codigo, altura, clase, material, tipo, uso, propietario, estado, direccion, geom)
SELECT s.codigo, NULLIF(s.altura::text,'')::numeric, s.clase, s.material, s.tipo, s.uso,
       s.propietario, s.estado, s.direccion, ST_Force2D(s.geom)::geometry(Point,3116)
FROM stg_poste s JOIN sc ON ST_Within(s.geom, sc.geom)
WHERE s.estado = 'OPERACION';

INSERT INTO luminaria (numero_luminaria, potencia, tipo_fuente, fabricante, circuito_ap,
                       localizacion, estado, direccion, geom)
SELECT s.numero_luminaria, NULLIF(s.potencia::text,'')::numeric, s.tipo_fuente_luminica,
       s.fabricante, s.circuito_ap, s.localizacion, s.estado, s.direccion,
       ST_Force2D(s.geom)::geometry(Point,3116)
FROM stg_luminaria s JOIN sc ON ST_Within(s.geom, sc.geom)
WHERE s.estado = 'OPERACION';

INSERT INTO transformador (nro_transformador, capacidad_kva, barrio, circuito, numero_fases,
                           porcentaje_carga, usuarios_con_contador, direccion, estado, geom)
SELECT s.nro_transformador::text, NULLIF(s.capacidad_nominal::text,'')::numeric, s.barrio,
       s.circuito_conn, s.numero_fases, NULLIF(s.porcentaje_carga::text,'')::integer,
       NULLIF(s.usuarios_con_cont::text,'')::integer, s.direccion, s.estado,
       ST_Force2D(s.geom)::geometry(Point,3116)
FROM stg_transformador s JOIN sc ON ST_Within(s.geom, sc.geom)
WHERE s.estado = 'OPERACION';

INSERT INTO red_baja (tipo, aislamiento, calibre, material, circuito, barrio, localizacion,
                      numero_fases, geom)
SELECT s.tipo, s.aislamiento, s.calibre, s.material, s.circuito_conn, s.barrio,
       s.localizacion_conn, s.numero_fases,
       ST_Multi(ST_CollectionExtract(ST_Intersection(ST_Force2D(s.geom), sc.geom), 2))
         ::geometry(MultiLineString,3116)
FROM stg_red_baja s JOIN sc ON ST_Intersects(s.geom, sc.geom)
WHERE s.estado = 'OPERACION'
  AND NOT ST_IsEmpty(ST_CollectionExtract(ST_Intersection(ST_Force2D(s.geom), sc.geom), 2));

INSERT INTO red_media (codigo, aislamiento, calibre, material, circuito, tension_kv,
                       localizacion, tipo_red, geom)
SELECT s.codigo, s.aislamiento, s.calibre, s.material, s.circuito_conn,
       NULLIF(s.tension_conn::text,'')::numeric, s.localizacion_conn, s.tipo_red_conn,
       ST_Multi(ST_CollectionExtract(ST_Intersection(ST_Force2D(s.geom), sc.geom), 2))
         ::geometry(MultiLineString,3116)
FROM stg_red_media s JOIN sc ON ST_Intersects(s.geom, sc.geom)
WHERE s.estado = 'OPERACION'
  AND NOT ST_IsEmpty(ST_CollectionExtract(ST_Intersection(ST_Force2D(s.geom), sc.geom), 2));

COMMIT;

-- Verificación
SELECT 'poste' t, count(*) FROM poste UNION ALL
SELECT 'luminaria', count(*) FROM luminaria UNION ALL
SELECT 'transformador', count(*) FROM transformador UNION ALL
SELECT 'red_baja', count(*) FROM red_baja UNION ALL
SELECT 'red_media', count(*) FROM red_media;

-- Opcional: borrar temporales
-- DROP TABLE stg_comuna, stg_poste, stg_luminaria, stg_transformador, stg_red_baja, stg_red_media;
