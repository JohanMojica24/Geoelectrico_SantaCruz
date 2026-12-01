--FUNCION PARA CALCULO DE RUTA MAS CORTA

CREATE OR REPLACE FUNCTION public.creaRutaMasLatLon(double precision, double precision, double precision, double precision)
RETURNS boolean AS
$BODY$
DECLARE
x1 alias for $1;
y1 alias for $2;
x2 alias for $3;
y2 alias for $4;
BEGIN
	EXECUTE 'CREATE OR REPLACE VIEW rutatemporal AS SELECT seq, node AS node, edge AS edge, cost, b.the_geom FROM pgr_dijkstra(''
                SELECT gid AS id,
                         source::integer,
                         target::integer,
                         costo::double precision AS cost
                        FROM redpeatonal_univalle'',
                (select o.id::integer from (
 select id, st_distance(the_geom, ST_SetSRID(st_makepoint('||x1||','||y1||'),4326)  )  from  redpeatonal_univalle_vertices_pgr  
 order by 2 asc limit 1  )as o),(select d.id::integer  from (
 select id, st_distance(the_geom, ST_SetSRID(st_makepoint('||x2||','||y2||'),4326)  )  from  redpeatonal_univalle_vertices_pgr  
 order by 2 asc limit 1  )as d), false ) a LEFT JOIN redpeatonal_univalle b ON (a.edge = b.gid);';
RETURN true ;
END;
$BODY$
LANGUAGE plpgsql;

-- 
-- PARA PROBAR LA FUNCION 
--SELECT creaRutaMasLatLon(x1,y1,x2,y2);


--Agregar un Div donde se muestre la distancia de la ruta calculada y el edificio más cercano a cada punto.


SELECT * FROM 
(SELECT pi.osm_id as pi_osmid, pi.name as pi_name, st_distance( st_transform(pi.the_geom,3115) , 
st_transform(  st_setsrid( st_makepoint( -76.53368, 3.370685 ),4326),3115)  ) as pi_distancia
from edificios_univalle as pi order by 3 asc  limit 1) as info_puntoinicial
 ,
(SELECT pf.osm_id as pf_osmid, pf.name as pf_name, st_distance( st_transform(pf.the_geom,3115) , 
st_transform(  st_setsrid( st_makepoint( -76.532328, 3.378311 ),4326),3115)  ) as pf_distancia
from edificios_univalle as pf order by 3 asc  limit 1) as info_puntofinal
,
(SELECT st_length(st_collect(st_transform(r.the_geom,3115))) as longitud_total_ruta FROM rutatemporal as r) as info_ruta;


-- MODIFICARE LA FUNCION PREVIAMENTE CREADA PARA AGREGAR ESTA VISTA


CREATE OR REPLACE FUNCTION public.creaRutaMasLatLon(double precision, double precision, double precision, double precision)
RETURNS boolean AS
$BODY$
DECLARE
x1 alias for $1;
y1 alias for $2;
x2 alias for $3;
y2 alias for $4;
BEGIN
	EXECUTE 'CREATE OR REPLACE VIEW rutatemporal AS SELECT seq, node AS node, edge AS edge, cost, b.the_geom FROM pgr_dijkstra(''
                SELECT gid AS id,
                         source::integer,
                         target::integer,
                         costo::double precision AS cost
                        FROM redpeatonal_univalle'',
                (select o.id::integer from (
 select id, st_distance(the_geom, ST_SetSRID(st_makepoint('||x1||','||y1||'),4326)  )  from  redpeatonal_univalle_vertices_pgr  
 order by 2 asc limit 1  )as o),(select d.id::integer  from (
 select id, st_distance(the_geom, ST_SetSRID(st_makepoint('||x2||','||y2||'),4326)  )  from  redpeatonal_univalle_vertices_pgr  
 order by 2 asc limit 1  )as d), false ) a LEFT JOIN redpeatonal_univalle b ON (a.edge = b.gid);';

 -- NUEVA VISTA (INFORMACION DE LA RUTA)

	EXECUTE 'CREATE OR REPLACE VIEW info_rutatemporal AS SELECT * FROM (SELECT pi.osm_id as pi_osmid, pi.name as pi_name, st_distance( st_transform(pi.the_geom,3115) , 
st_transform(  st_setsrid( st_makepoint( '||x1||','||y1||'),4326),3115)  ) as pi_distancia
from edificios_univalle as pi order by 3 asc  limit 1) as info_puntoinicial,(SELECT pf.osm_id as pf_osmid, pf.name as pf_name, st_distance( st_transform(pf.the_geom,3115) , 
st_transform(  st_setsrid( st_makepoint( '||x2||','||y2||' ),4326),3115)  ) as pf_distancia
from edificios_univalle as pf order by 3 asc  limit 1) as info_puntofinal,(SELECT st_length(st_collect(st_transform(r.the_geom,3115))) as longitud_total_ruta FROM rutatemporal as r) as info_ruta;';
RETURN true ;
END;
$BODY$
LANGUAGE plpgsql;

--PRUEBA
SELECT *FROM info_rutatemporal;




