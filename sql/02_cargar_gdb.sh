#!/bin/bash
GDB="/var/www/html/www-geo/datos/REDES_MEDELLIN.gdb"
SHP="/var/www/html/www-geo/datos/Comunas_Medellin/limite_catastral_de_comun.shp"
PG="PG:dbname=geoelectrico user=user password=user host=localhost"

ogr2ogr -f PostgreSQL "$PG" -overwrite -t_srs EPSG:3116 -lco GEOMETRY_NAME=geom -lco FID=gid -lco PRECISION=NO -nln stg_comuna "$SHP"
ogr2ogr -f PostgreSQL "$PG" -overwrite -t_srs EPSG:3116 -lco GEOMETRY_NAME=geom -lco FID=gid -lco PRECISION=NO -nln stg_poste "$GDB" Postes_SantCruz
ogr2ogr -f PostgreSQL "$PG" -overwrite -t_srs EPSG:3116 -lco GEOMETRY_NAME=geom -lco FID=gid -lco PRECISION=NO -nln stg_luminaria "$GDB" Luminarias_SantCruz
ogr2ogr -f PostgreSQL "$PG" -overwrite -t_srs EPSG:3116 -lco GEOMETRY_NAME=geom -lco FID=gid -lco PRECISION=NO -nln stg_transformador "$GDB" Transformadores_SantCruz
ogr2ogr -f PostgreSQL "$PG" -overwrite -t_srs EPSG:3116 -lco GEOMETRY_NAME=geom -lco FID=gid -lco PRECISION=NO -nln stg_red_baja -nlt PROMOTE_TO_MULTI "$GDB" Linea_BajaTension_SantCruz
ogr2ogr -f PostgreSQL "$PG" -overwrite -t_srs EPSG:3116 -lco GEOMETRY_NAME=geom -lco FID=gid -lco PRECISION=NO -nln stg_red_media -nlt PROMOTE_TO_MULTI "$GDB" Linea_MediaTension_SantCruz

echo "Carga finalizada."
