#!/bin/bash
# =====================================================================
# Carga la GDB y el límite de comunas a tablas temporales stg_* en PostGIS.
# Ejecutar en la VM (terminal). Ajusta GDB, SHP y los datos de conexión.
# =====================================================================
GDB="/home/user/datos/REDES_MEDELLIN.gdb"
SHP="/home/user/datos/Comunas_Medellin/limite_catastral_de_comun.shp"
PG="PG:dbname=geoelectrico user=user password=user host=localhost"

OPTS="-f PostgreSQL $PG -overwrite -t_srs EPSG:3116 -lco GEOMETRY_NAME=geom -lco FID=gid -lco PRECISION=NO"

ogr2ogr $OPTS -nln stg_comuna        "$SHP"
ogr2ogr $OPTS -nln stg_poste         "$GDB" Postes_SantCruz
ogr2ogr $OPTS -nln stg_luminaria     "$GDB" Luminarias_SantCruz
ogr2ogr $OPTS -nln stg_transformador "$GDB" Transformadores_SantCruz
ogr2ogr $OPTS -nln stg_red_baja  -nlt PROMOTE_TO_MULTI "$GDB" Linea_BajaTension_SantCruz
ogr2ogr $OPTS -nln stg_red_media -nlt PROMOTE_TO_MULTI "$GDB" Linea_MediaTension_SantCruz

echo "Listo. Verifica con:  psql -d geoelectrico -c '\dt stg_*'"
