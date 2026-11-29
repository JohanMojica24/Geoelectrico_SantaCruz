-- =====================================================================
-- 05_datos_demo.sql  -  Usuarios y reportes de PRUEBA (para ver los mapas)
-- Contraseñas demo:  admin@geo.co / Admin123   y   usuarioN@geo.co / Usuario123
-- (hash bcrypt con pgcrypto; la API lo verificará con la librería bcrypt)
-- Se pueden borrar luego:  DELETE FROM reporte; DELETE FROM usuario WHERE email LIKE '%@geo.co';
-- =====================================================================
INSERT INTO usuario (nombre, email, password_hash, rol) VALUES
 ('Administrador EPM', 'admin@geo.co', crypt('Admin123', gen_salt('bf')), 'ADMIN')
ON CONFLICT (email) DO NOTHING;

INSERT INTO usuario (nombre, email, password_hash, rol)
SELECT n, lower(replace(n,' ','')) || '@geo.co', crypt('Usuario123', gen_salt('bf')), 'USUARIO'
FROM unnest(ARRAY['Usuario1','Usuario2','Usuario3','Usuario4','Usuario5','Usuario6']) AS n
ON CONFLICT (email) DO NOTHING;

DO $$
DECLARE
    i int; v_cat record; v_pt geometry; v_user int; v_estado text;
    v_dias numeric; v_hot geometry[]; v_c geometry; v_dir text;
    v_n int := 500;
    v_usuarios int[];
BEGIN
    SELECT array_agg(id) INTO v_usuarios FROM usuario WHERE rol = 'USUARIO';
    -- 4 focos de falla (puntos aleatorios de la red) para que haya clústeres reales
    SELECT array_agg(geom) INTO v_hot FROM
        (SELECT geom FROM transformador ORDER BY random() LIMIT 4) t;

    FOR i IN 1..v_n LOOP
        -- selección ponderada: más fallas de luminarias que de transformadores
        SELECT * INTO v_cat FROM categoria_reporte
        ORDER BY power(random(), 1.0 / (CASE nombre
            WHEN 'Luminaria apagada'         THEN 6.0
            WHEN 'Luminaria intermitente'    THEN 3.0
            WHEN 'Luminaria encendida de día' THEN 2.0
            WHEN 'Poste dañado o inclinado'  THEN 3.0
            WHEN 'Cable caído o suelto'      THEN 3.0
            WHEN 'Corte de energía'          THEN 2.0
            ELSE 1.5 END)) DESC LIMIT 1;
        v_c := CASE WHEN random() < 0.6 THEN v_hot[1 + floor(random()*4)::int] ELSE NULL END;
        v_dir := NULL; v_pt := NULL;

        IF v_cat.tipo_activo = 'LUMINARIA' THEN
            SELECT geom, direccion INTO v_pt, v_dir FROM luminaria
            WHERE v_c IS NULL OR ST_DWithin(geom, v_c, 250) ORDER BY random() LIMIT 1;
        ELSIF v_cat.tipo_activo = 'POSTE' THEN
            SELECT geom, direccion INTO v_pt, v_dir FROM poste
            WHERE v_c IS NULL OR ST_DWithin(geom, v_c, 250) ORDER BY random() LIMIT 1;
        ELSIF v_cat.tipo_activo = 'TRANSFORMADOR' THEN
            SELECT geom, direccion INTO v_pt, v_dir FROM transformador
            WHERE v_c IS NULL OR ST_DWithin(geom, v_c, 400) ORDER BY random() LIMIT 1;
        ELSE
            SELECT geom, direccion INTO v_pt, v_dir FROM poste
            WHERE v_c IS NULL OR ST_DWithin(geom, v_c, 250) ORDER BY random() LIMIT 1;
        END IF;
        CONTINUE WHEN v_pt IS NULL;
        -- pequeño desplazamiento (±6 m) para simular reportes imprecisos
        v_pt := ST_Translate(v_pt, (random()-0.5)*12, (random()-0.5)*12);

        v_dias := random() * 90;
        v_estado := CASE
            WHEN v_dias > 45 THEN (ARRAY['RESUELTO','RESUELTO','RESUELTO','RECHAZADO'])[1+floor(random()*4)::int]
            WHEN v_dias > 15 THEN (ARRAY['RESUELTO','ASIGNADO','EN_REVISION','RESUELTO'])[1+floor(random()*4)::int]
            ELSE (ARRAY['RECIBIDO','RECIBIDO','EN_REVISION','ASIGNADO'])[1+floor(random()*4)::int] END;

        INSERT INTO reporte (usuario_id, categoria_id, severidad, descripcion, estado,
                             metodo_ingreso, direccion_texto, geom, created_at)
        VALUES (v_usuarios[1 + floor(random()*array_length(v_usuarios,1))::int],
                v_cat.id, 1 + floor(random()*3)::int, 'Reporte de prueba: ' || v_cat.nombre,
                v_estado, (ARRAY['MAPA','GPS','DIRECCION','ACTIVO'])[1+floor(random()*4)::int],
                v_dir, v_pt, now() - (v_dias || ' days')::interval);
    END LOOP;
END $$;

-- Ajusta la bitácora al estado final de cada reporte de prueba
UPDATE reporte_historial h SET fecha = r.created_at
FROM reporte r WHERE h.reporte_id = r.id AND h.estado_anterior IS NULL;

SELECT estado, count(*) FROM reporte GROUP BY estado ORDER BY 2 DESC;
