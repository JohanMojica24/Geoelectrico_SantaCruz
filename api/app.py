"""
API REST - Plataforma de reporte de fallas eléctricas (Comuna 2 Santa Cruz, Medellín)
Geoinformación en la Web 2026-II

Arquitectura: cliente (HTML/JS + Leaflet)  <->  API Flask  <->  PostgreSQL/PostGIS
La lógica espacial vive en funciones SQL (sql/04_funciones.sql); la API valida,
autentica (JWT), autoriza por rol (USUARIO / ADMIN) y entrega JSON/GeoJSON.
"""
import datetime
import decimal
import os
import re
import json
import redis as redis_lib

import bcrypt
import jwt
import psycopg2
from flask import Flask, jsonify, request, g
from flask.json.provider import DefaultJSONProvider
from flask_cors import CORS
from functools import wraps
from psycopg2 import errors, extras, pool

# ----------------------------------------------------------------- configuración
DB = dict(
    host=os.environ.get("DB_HOST", "localhost"),
    port=int(os.environ.get("DB_PORT", "5432")),
    dbname=os.environ.get("DB_NAME", "geoelectrico"),
    user=os.environ.get("DB_USER", "user"),
    password=os.environ.get("DB_PASSWORD", "user"),
    client_encoding="UTF8",
)
JWT_SECRET = os.environ.get("JWT_SECRET", "dev-secret-solo-para-desarrollo-no-usar-en-produccion")
JWT_HORAS = 8

ESTADOS = ("RECIBIDO", "EN_REVISION", "ASIGNADO", "RESUELTO", "RECHAZADO")
METODOS = ("MAPA", "GPS", "DIRECCION", "ACTIVO")
# tipo de activo -> (tabla, columna que identifica al activo)  (lista blanca)
ACTIVOS = {
    "LUMINARIA": ("luminaria", "numero_luminaria"),
    "POSTE": ("poste", "codigo"),
    "TRANSFORMADOR": ("transformador", "nro_transformador"),
}
EMAIL_RE = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")


class Provider(DefaultJSONProvider):
    ensure_ascii = False
    sort_keys = False

    @staticmethod
    def default(o):
        if isinstance(o, (datetime.datetime, datetime.date)):
            return o.isoformat()
        if isinstance(o, decimal.Decimal):
            return float(o)
        return DefaultJSONProvider.default(o)


app = Flask(__name__)
app.json = Provider(app)
CORS(app)  # el frontend (Apache :90) y la API (:5000) están en orígenes distintos


# ----------------------------------------------------------------- base de datos
_pool = None


def db(sql, params=None, fetch="all"):
    """Ejecuta una sentencia con parámetros (sin concatenar texto) y confirma."""
    global _pool
    if _pool is None:
        _pool = pool.ThreadedConnectionPool(1, 10, **DB)
    conn = _pool.getconn()
    try:
        with conn.cursor(cursor_factory=extras.RealDictCursor) as cur:
            cur.execute(sql, params)
            result = {"all": cur.fetchall, "one": cur.fetchone}.get(fetch, lambda: None)()
        conn.commit()
        return result
    except Exception:
        conn.rollback()
        raise
    finally:
        _pool.putconn(conn)


# ----------------------------------------------------------------- errores
class ApiError(Exception):
    def __init__(self, msg, status=400):
        super().__init__(msg)
        self.msg, self.status = msg, status


@app.errorhandler(ApiError)
def _api_error(e):
    return jsonify(error=e.msg), e.status


@app.errorhandler(psycopg2.Error)
def _db_error(e):
    msg = getattr(getattr(e, "diag", None), "message_primary", None) or str(e)
    if isinstance(e, errors.RaiseException):          # RAISE EXCEPTION de nuestras funciones
        return jsonify(error=msg), 400
    if isinstance(e, errors.UniqueViolation):
        return jsonify(error="El registro ya existe"), 409
    if isinstance(e, (errors.ForeignKeyViolation, errors.CheckViolation,
                      errors.NotNullViolation, errors.InvalidTextRepresentation)):
        return jsonify(error="Datos inválidos"), 400
    app.logger.exception("Error de base de datos")
    return jsonify(error="Error interno de base de datos"), 500


@app.errorhandler(404)
def _404(e):
    return jsonify(error="Ruta no encontrada"), 404


@app.errorhandler(405)
def _405(e):
    return jsonify(error="Método no permitido"), 405


# ----------------------------------------------------------------- utilidades
def body():
    return request.get_json(silent=True) or {}


def need(data, *campos):
    faltan = [c for c in campos if data.get(c) in (None, "")]
    if faltan:
        raise ApiError("Faltan campos: " + ", ".join(faltan))


def arg_date(nombre):
    v = request.args.get(nombre)
    if not v:
        return None
    try:
        return datetime.date.fromisoformat(v)
    except ValueError:
        raise ApiError(f"'{nombre}' debe tener formato AAAA-MM-DD")


def arg_num(nombre, defecto, minimo, maximo, tipo=float):
    v = request.args.get(nombre)
    if v in (None, ""):
        return defecto
    try:
        n = tipo(v)
    except ValueError:
        raise ApiError(f"'{nombre}' debe ser numérico")
    if not minimo <= n <= maximo:
        raise ApiError(f"'{nombre}' debe estar entre {minimo} y {maximo}")
    return n


def coords(data):
    try:
        lon, lat = float(data["lon"]), float(data["lat"])
    except (KeyError, TypeError, ValueError):
        raise ApiError("lon y lat deben ser numéricos")
    if not (-180 <= lon <= 180 and -90 <= lat <= 90):
        raise ApiError("Coordenadas fuera de rango")
    return lon, lat


# ----------------------------------------------------------------- autenticación
def crear_token(u):
    exp = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(hours=JWT_HORAS)
    return jwt.encode({"sub": str(u["id"]), "rol": u["rol"], "nombre": u["nombre"], "exp": exp},
                      JWT_SECRET, algorithm="HS256")


def auth(roles=None):
    """Decorador: exige token válido y, opcionalmente, uno de los roles dados."""
    def deco(f):
        @wraps(f)
        def wrapper(*a, **k):
            h = request.headers.get("Authorization", "")
            if not h.startswith("Bearer "):
                raise ApiError("Token requerido", 401)
            try:
                data = jwt.decode(h[7:], JWT_SECRET, algorithms=["HS256"])
            except jwt.ExpiredSignatureError:
                raise ApiError("La sesión expiró, inicia sesión de nuevo", 401)
            except jwt.InvalidTokenError:
                raise ApiError("Token inválido", 401)
            u = db("SELECT id, nombre, email, rol, activo FROM usuario WHERE id=%s",
                   (int(data["sub"]),), "one")
            if not u or not u["activo"]:
                raise ApiError("Usuario no válido", 401)
            if roles and u["rol"] not in roles:
                raise ApiError("No tienes permisos para esta acción", 403)
            g.user = u
            return f(*a, **k)
        return wrapper
    return deco


admin_only = auth(("ADMIN",))
logged = auth()


@app.post("/api/auth/registro")
def registro():
    d = body()
    need(d, "nombre", "email", "password")
    email = d["email"].strip().lower()
    if not EMAIL_RE.match(email):
        raise ApiError("Correo inválido")
    if len(d["password"]) < 6:
        raise ApiError("La contraseña debe tener al menos 6 caracteres")
    h = bcrypt.hashpw(d["password"].encode(), bcrypt.gensalt()).decode()
    u = db("INSERT INTO usuario (nombre, email, password_hash, rol) "
           "VALUES (%s,%s,%s,'USUARIO') RETURNING id, nombre, email, rol",
           (d["nombre"].strip(), email, h), "one")
    return jsonify(token=crear_token(u), usuario=u), 201


@app.post("/api/auth/login")
def login():
    d = body()
    need(d, "email", "password")
    u = db("SELECT id, nombre, email, rol, activo, password_hash FROM usuario WHERE email=%s",
           (d["email"].strip().lower(),), "one")
    ok = u and u["activo"] and bcrypt.checkpw(d["password"].encode(), u["password_hash"].encode())
    if not ok:
        raise ApiError("Correo o contraseña incorrectos", 401)
    u.pop("password_hash")
    return jsonify(token=crear_token(u), usuario=u)


@app.get("/api/auth/yo")
@logged
def yo():
    return jsonify(g.user)


@app.get("/api/health")
def health():
    db("SELECT 1", fetch=None)
    return jsonify(status="ok")


# ----------------------------------------------------------------- catálogos
@app.get("/api/categorias")
def categorias():
    return jsonify(db("SELECT id, nombre, tipo_activo, descripcion FROM categoria_reporte ORDER BY id"))


@app.get("/api/barrios")
@logged
def barrios():
    rows = db("SELECT DISTINCT barrio FROM transformador WHERE barrio IS NOT NULL ORDER BY 1")
    return jsonify([r["barrio"] for r in rows])


# ----------------------------------------------------------------- ROL USUARIO: ingreso
@app.post("/api/reportes")
@logged
def crear_reporte():
    d = body()
    need(d, "categoria_id", "metodo_ingreso", "lon", "lat")
    if d["metodo_ingreso"] not in METODOS:
        raise ApiError("metodo_ingreso debe ser: " + ", ".join(METODOS))
    lon, lat = coords(d)
    try:
        sev = int(d.get("severidad", 1))
        cat = int(d["categoria_id"])
        act = int(d["activo_id"]) if d.get("activo_id") not in (None, "") else None
    except (TypeError, ValueError):
        raise ApiError("severidad, categoria_id y activo_id deben ser enteros")
    if sev not in (1, 2, 3):
        raise ApiError("severidad debe ser 1 (baja), 2 (media) o 3 (alta)")
    r = db("SELECT fn_crear_reporte(%s::integer, %s::integer, %s::smallint, %s::text, %s::text, "
           "%s::float8, %s::float8, %s::text, %s::text, %s::integer) AS id",
           (g.user["id"], cat, sev, (d.get("descripcion") or "")[:500], d["metodo_ingreso"],
            lon, lat, (d.get("direccion_texto") or None), (d.get("foto_url") or None), act), "one")
    rep = db("SELECT * FROM v_reporte_api WHERE id=%s", (r["id"],), "one")
    return jsonify(rep), 201


@app.get("/api/activos")
@logged
def buscar_activos():
    """Búsqueda de un poste/luminaria/transformador por código o dirección (ingreso por activo)."""
    tipo = (request.args.get("tipo") or "").upper()
    q = (request.args.get("q") or "").strip()
    if tipo not in ACTIVOS:
        raise ApiError("tipo debe ser: " + ", ".join(ACTIVOS))
    if len(q) < 2:
        raise ApiError("Escribe al menos 2 caracteres")
    tabla, col = ACTIVOS[tipo]
    rows = db(f"SELECT gid AS id, {col}::text AS codigo, direccion, "
              f"ST_X(ST_Transform(geom,4326)) AS lon, ST_Y(ST_Transform(geom,4326)) AS lat "
              f"FROM {tabla} WHERE {col}::text ILIKE %s OR direccion ILIKE %s "
              f"ORDER BY {col}::text LIMIT 20", (f"%{q}%", f"%{q}%"))
    return jsonify(rows)


@app.get("/api/activos/cercano")
@logged
def activo_cercano():
    """Activo más cercano a un punto (vista previa del 'snap' antes de enviar el reporte)."""
    tipo = (request.args.get("tipo") or "").upper()
    if tipo not in ACTIVOS:
        raise ApiError("tipo debe ser: " + ", ".join(ACTIVOS))
    lon, lat = coords(request.args)
    radio = arg_num("radio", 30, 1, 500)
    tabla, col = ACTIVOS[tipo]
    row = db(f"SELECT t.gid AS id, t.{col}::text AS codigo, t.direccion, round(a.distancia,1) AS distancia, "
             f"ST_X(ST_Transform(t.geom,4326)) AS lon, ST_Y(ST_Transform(t.geom,4326)) AS lat "
             f"FROM fn_activo_cercano(ST_Transform(ST_SetSRID(ST_MakePoint(%s,%s),4326),3116), %s, %s::numeric) a "
             f"JOIN {tabla} t ON t.gid = a.activo_id", (lon, lat, tipo, radio), "one")
    return jsonify(row)  # null si no hay activo dentro del radio


# ----------------------------------------------------------------- ROL USUARIO: consulta
def filtros_reporte():
    return (arg_date("desde"), arg_date("hasta"),
            arg_num("categoria", None, 1, 10**6, int),
            request.args.get("estado") or None,
            request.args.get("barrio") or None)


@app.get("/api/reportes")
@logged
def reportes_geojson():
    desde, hasta, cat, estado, barrio = filtros_reporte()
    if estado and estado not in ESTADOS:
        raise ApiError("estado inválido")
    usuario = g.user["id"] if request.args.get("mios") in ("1", "true") else None
    r = db("SELECT fn_reportes_geojson(%s::date, %s::date, %s::integer, %s::text, %s::text, %s::integer) AS gj",
           (desde, hasta, cat, estado, barrio, usuario), "one")
    return jsonify(r["gj"])


ORDEN = {"fecha": "r.created_at", "severidad": "r.severidad", "estado": "r.estado",
         "categoria": "c.nombre", "barrio": "r.barrio", "id": "r.id"}


@app.get("/api/reportes/lista")
@logged
def reportes_lista():
    """Listado tabular, filtrable, ordenable y paginado."""
    desde, hasta, cat, estado, barrio = filtros_reporte()
    if estado and estado not in ESTADOS:
        raise ApiError("estado inválido")
    q = (request.args.get("q") or "").strip()
    pagina = arg_num("pagina", 1, 1, 10**6, int)
    por = arg_num("por_pagina", 15, 1, 100, int)
    orden = ORDEN.get(request.args.get("orden", "fecha"), "r.created_at")
    sentido = "ASC" if request.args.get("sentido", "desc").lower() == "asc" else "DESC"
    usuario = g.user["id"] if request.args.get("mios") in ("1", "true") else None
    rows = db(f"""
        SELECT r.id, c.nombre AS categoria, r.severidad, r.estado, r.barrio, r.circuito,
               r.metodo_ingreso, r.descripcion, u.nombre AS usuario, r.created_at,
               r.lon, r.lat, count(*) OVER() AS total
        FROM reporte r JOIN categoria_reporte c ON c.id=r.categoria_id JOIN usuario u ON u.id=r.usuario_id
        WHERE (%s::date IS NULL OR r.created_at >= %s::date)
          AND (%s::date IS NULL OR r.created_at <  %s::date + 1)
          AND (%s::integer IS NULL OR r.categoria_id = %s::integer)
          AND (%s::text IS NULL OR r.estado = %s::text)
          AND (%s::text IS NULL OR r.barrio = %s::text)
          AND (%s::integer IS NULL OR r.usuario_id = %s::integer)
          AND (%s = '' OR r.descripcion ILIKE %s OR c.nombre ILIKE %s OR r.barrio ILIKE %s)
        ORDER BY {orden} {sentido}, r.id DESC LIMIT %s OFFSET %s""",
        (desde, desde, hasta, hasta, cat, cat, estado, estado, barrio, barrio, usuario, usuario,
         q, f"%{q}%", f"%{q}%", f"%{q}%", por, (pagina - 1) * por))
    total = rows[0]["total"] if rows else 0
    for r in rows:
        r.pop("total")
    return jsonify(total=total, pagina=pagina, por_pagina=por, datos=rows)


@app.get("/api/reportes/<int:rid>")
@logged
def reporte_detalle(rid):
    rep = db("SELECT * FROM v_reporte_api WHERE id=%s", (rid,), "one")
    if not rep:
        raise ApiError("Reporte no encontrado", 404)
    rep["historial"] = db("SELECT estado_anterior, estado_nuevo, nota, fecha "
                          "FROM reporte_historial WHERE reporte_id=%s ORDER BY id", (rid,))
    return jsonify(rep)


# ----------------------------------------------------------------- estadísticas (ambos roles)
@app.get("/api/stats/categoria")
@logged
def stats_categoria():
    return jsonify(db("SELECT * FROM fn_stats_por_categoria(%s::date, %s::date)",
                      (arg_date("desde"), arg_date("hasta"))))


@app.get("/api/stats/estado")
@logged
def stats_estado():
    return jsonify(db("SELECT * FROM fn_stats_por_estado(%s::date, %s::date)",
                      (arg_date("desde"), arg_date("hasta"))))


@app.get("/api/stats/categoria-barrio")
@logged
def stats_cat_barrio():
    return jsonify(db("SELECT * FROM fn_stats_categoria_barrio(%s::date, %s::date)",
                      (arg_date("desde"), arg_date("hasta"))))


@app.get("/api/stats/tendencia")
@logged
def stats_tendencia():
    periodo = request.args.get("periodo", "week")
    if periodo not in ("day", "week", "month"):
        raise ApiError("periodo debe ser day, week o month")
    return jsonify(db("SELECT * FROM fn_tendencia(%s::date, %s::date, %s::text, %s::integer)",
                      (arg_date("desde"), arg_date("hasta"), periodo,
                       arg_num("categoria", None, 1, 10**6, int))))


# ----------------------------------------------------------------- ROL ADMINISTRADOR
@app.get("/api/admin/clusters")
@admin_only
def admin_clusters():
    return jsonify(db("SELECT * FROM fn_clusters(%s::numeric, %s::integer, %s::date, %s::date)",
                      (arg_num("eps", 100, 10, 2000), arg_num("minpts", 3, 2, 100, int),
                       arg_date("desde"), arg_date("hasta"))))


@app.get("/api/admin/densidad")
@admin_only
def admin_densidad():
    return jsonify(db("SELECT * FROM fn_densidad_hex(%s::numeric, %s::date, %s::date)",
                      (arg_num("lado", 100, 30, 1000), arg_date("desde"), arg_date("hasta"))))


@app.get("/api/admin/area-influencia")
@admin_only
def admin_area():
    return jsonify(db("SELECT * FROM fn_area_influencia(%s::numeric, %s::date, %s::date)",
                      (arg_num("radio", 100, 10, 1000), arg_date("desde"), arg_date("hasta")), "one"))


@app.get("/api/admin/usuarios-activos")
@admin_only
def admin_usuarios():
    return jsonify(db("SELECT * FROM fn_usuarios_activos(%s::integer, %s::date, %s::date)",
                      (arg_num("limite", 10, 1, 100, int), arg_date("desde"), arg_date("hasta"))))


@app.patch("/api/admin/reportes/<int:rid>/estado")
@admin_only
def admin_estado(rid):
    d = body()
    need(d, "estado")
    if d["estado"] not in ESTADOS:
        raise ApiError("estado debe ser: " + ", ".join(ESTADOS))
    db("SELECT fn_cambiar_estado(%s::integer, %s::text, %s::integer, %s::text)",
       (rid, d["estado"], g.user["id"], (d.get("nota") or None)), None)
    return jsonify(ok=True)


@app.patch("/api/admin/reportes/<int:rid>/ubicacion")
@admin_only
def admin_mover(rid):
    lon, lat = coords(body())
    db("SELECT fn_mover_reporte(%s::integer, %s::float8, %s::float8)", (rid, lon, lat), None)
    return jsonify(ok=True, reporte=db("SELECT * FROM v_reporte_api WHERE id=%s", (rid,), "one"))


@app.get("/api/admin/reportes/<int:rid>/historial")
@admin_only
def admin_historial(rid):
    return jsonify(db("SELECT h.estado_anterior, h.estado_nuevo, u.nombre AS admin, h.nota, h.fecha "
                      "FROM reporte_historial h LEFT JOIN usuario u ON u.id=h.admin_id "
                      "WHERE h.reporte_id=%s ORDER BY h.id", (rid,)))


@app.delete("/api/admin/reportes/<int:rid>")
@admin_only
def admin_eliminar(rid):
    r = db("SELECT fn_eliminar_reporte(%s::integer) AS ok", (rid,), "one")
    if not r["ok"]:
        raise ApiError("Reporte no encontrado", 404)
    return jsonify(ok=True)


@app.delete("/api/admin/reportes")
@admin_only
def admin_eliminar_rango():
    desde, hasta = arg_date("desde"), arg_date("hasta")
    if not desde or not hasta:
        raise ApiError("Debes indicar desde y hasta (AAAA-MM-DD)")
    r = db("SELECT fn_eliminar_reportes_rango(%s::date, %s::date) AS n", (desde, hasta), "one")
    return jsonify(ok=True, eliminados=r["n"])

@app.get("/api/admin/cuadrillas")
@admin_only
def admin_cuadrillas():
    """Devuelve las posiciones en vivo de las cuadrillas desde Tile38."""
    try:
        t38 = redis_lib.Redis(host="localhost", port=9851, decode_responses=True)
        res = t38.execute_command("SCAN", "cuadrillas")
        items = res[1] if len(res) > 1 else []
        salida = []
        for it in items:
            cid = it[0]
            geom = json.loads(it[1]) if isinstance(it[1], str) else it[1]
            campos = t38.execute_command("GET", "cuadrillas", cid, "WITHFIELDS")
            en_geo = 0
            if len(campos) > 1 and isinstance(campos[1], list):
                for i in range(0, len(campos[1]), 2):
                    if campos[1][i] == "en_geocerca":
                        en_geo = int(campos[1][i + 1])
            lon, lat = geom["coordinates"]
            salida.append({"id": cid, "lon": lon, "lat": lat, "en_geocerca": bool(en_geo)})
        return jsonify(salida)
    except Exception:
        return jsonify([])

@app.post("/api/admin/reportes/<int:rid>/despachar")
@admin_only
def admin_despachar_cuadrilla(rid):
    """Consulta en Tile38 la cuadrilla más cercana al reporte, la despacha y marca el reporte ASIGNADO."""
    rep = db("SELECT id, lon, lat, categoria FROM v_reporte_api WHERE id=%s", (rid,), "one")
    if not rep:
        raise ApiError("Reporte no encontrado", 404)
    try:
        t38 = redis_lib.Redis(host="localhost", port=9851, decode_responses=True)
        cercanas = t38.execute_command("NEARBY", "cuadrillas", "DISTANCE", "POINT", rep["lat"], rep["lon"], 5000)
        items = cercanas[1] if len(cercanas) > 1 else []
        if not items:
            raise ApiError("No hay cuadrillas activas en Tile38", 400)
        cid, dist = items[0][0], round(float(items[0][1]), 1)
        # Registrar destino en Tile38
        t38.execute_command("SET", "destinos", cid, "FIELD", "reporte_id", rid, "POINT", rep["lat"], rep["lon"])
        # Cambiar estado del reporte a ASIGNADO en PostgreSQL
        db("SELECT fn_cambiar_estado(%s::integer, 'ASIGNADO', %s::integer, %s::text)",
           (rid, g.user["id"], f"Despachada {cid} (a {dist} m por Tile38)"), None)
        return jsonify(ok=True, cuadrilla=cid, distancia_m=dist)
    except ApiError:
        raise
    except Exception as e:
        raise ApiError(f"Error en despacho tiempo real: {e}", 500)

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000, debug=False)
