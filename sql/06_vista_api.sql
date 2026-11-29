-- =====================================================================
-- 06_vista_api.sql  -  Vista que usa la API para devolver un reporte completo
-- =====================================================================
CREATE OR REPLACE VIEW v_reporte_api AS
SELECT r.id, r.categoria_id, c.nombre AS categoria, r.tipo_activo, r.activo_id,
       r.distancia_activo_m, r.severidad, r.estado, r.metodo_ingreso, r.direccion_texto,
       r.descripcion, r.barrio, r.circuito, r.usuario_id, u.nombre AS usuario,
       r.lon, r.lat, r.created_at, r.updated_at
FROM reporte r
JOIN categoria_reporte c ON c.id = r.categoria_id
JOIN usuario u ON u.id = r.usuario_id;
