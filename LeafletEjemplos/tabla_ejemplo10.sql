

CREATE TABLE reporte_ejemplo(
	id serial primary key,
	x double precision,
	y double precision,
    opcion_registrada varchar(50),
    nombre varchar(50),
    valor integer,
    fecha_registro date
);