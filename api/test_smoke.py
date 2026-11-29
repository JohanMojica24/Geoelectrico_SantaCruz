"""
Prueba rápida de la API (usa el cliente de pruebas de Flask, no necesita levantar el servidor).
Requiere la BD cargada con sql/01..06 y los datos demo (05).
Uso:   python3 test_smoke.py
"""
import sys
from app import app

c = app.test_client()
fallos = 0


def check(nombre, cond, extra=""):
    global fallos
    print(("OK   " if cond else "FALLA"), nombre, extra if not cond else "")
    fallos += 0 if cond else 1


def hdr(t):
    return {"Authorization": "Bearer " + t}


# --- autenticación
r = c.post("/api/auth/login", json={"email": "admin@geo.co", "password": "Admin123"})
check("login admin", r.status_code == 200)
adm = r.get_json()["token"]
r = c.post("/api/auth/login", json={"email": "usuario1@geo.co", "password": "Usuario123"})
check("login usuario", r.status_code == 200)
usr = r.get_json()["token"]
check("login incorrecto -> 401", c.post("/api/auth/login", json={"email": "admin@geo.co", "password": "x"}).status_code == 401)
check("sin token -> 401", c.get("/api/reportes").status_code == 401)
r = c.post("/api/auth/registro", json={"nombre": "Nuevo", "email": "nuevo_test@geo.co", "password": "abc12345"})
check("registro", r.status_code in (201, 409))

# --- usuario
r = c.get("/api/categorias")
check("categorias", r.status_code == 200 and len(r.get_json()) == 7)
r = c.get("/api/reportes?estado=RECIBIDO", headers=hdr(usr))
gj = r.get_json()
check("geojson reportes", r.status_code == 200 and gj["type"] == "FeatureCollection", str(gj)[:100])
r = c.get("/api/reportes/lista?por_pagina=5&orden=severidad&sentido=desc", headers=hdr(usr))
l = r.get_json()
check("lista paginada", r.status_code == 200 and len(l["datos"]) == 5 and l["total"] > 5)
check("lista filtro texto", c.get("/api/reportes/lista?q=apagada", headers=hdr(usr)).get_json()["total"] > 0)
check("stats categoria", len(c.get("/api/stats/categoria", headers=hdr(usr)).get_json()) == 7)
check("stats tendencia", c.get("/api/stats/tendencia?periodo=month", headers=hdr(usr)).status_code == 200)
check("stats cat-barrio", c.get("/api/stats/categoria-barrio", headers=hdr(usr)).status_code == 200)
check("periodo inválido -> 400", c.get("/api/stats/tendencia?periodo=x", headers=hdr(usr)).status_code == 400)
check("fecha inválida -> 400", c.get("/api/reportes?desde=hoy", headers=hdr(usr)).status_code == 400)

# punto dentro de la comuna: el primer reporte
f = gj["features"][0] if gj["features"] else c.get("/api/reportes", headers=hdr(usr)).get_json()["features"][0]
lon, lat = f["geometry"]["coordinates"]
r = c.post("/api/reportes", headers=hdr(usr), json={
    "categoria_id": 1, "severidad": 3, "descripcion": "prueba api", "metodo_ingreso": "MAPA", "lon": lon, "lat": lat})
check("crear reporte", r.status_code == 201, r.get_data(as_text=True)[:150])
nuevo = r.get_json() if r.status_code == 201 else {}
check("reporte con barrio calculado", bool(nuevo.get("barrio")))
r = c.post("/api/reportes", headers=hdr(usr), json={
    "categoria_id": 1, "metodo_ingreso": "GPS", "lon": -75.60, "lat": 6.20})
check("fuera de la comuna -> 400", r.status_code == 400, r.get_data(as_text=True)[:100])
check("método inválido -> 400", c.post("/api/reportes", headers=hdr(usr), json={
    "categoria_id": 1, "metodo_ingreso": "X", "lon": lon, "lat": lat}).status_code == 400)
check("buscar activos", c.get("/api/activos?tipo=POSTE&q=Z1", headers=hdr(usr)).status_code == 200)
r = c.get(f"/api/activos/cercano?tipo=LUMINARIA&lon={lon}&lat={lat}&radio=200", headers=hdr(usr))
check("activo cercano", r.status_code == 200)
check("detalle + historial", "historial" in c.get(f"/api/reportes/{nuevo['id']}", headers=hdr(usr)).get_json())

# --- permisos
check("usuario no entra a admin -> 403", c.get("/api/admin/clusters", headers=hdr(usr)).status_code == 403)
check("usuario no borra -> 403", c.delete(f"/api/admin/reportes/{nuevo['id']}", headers=hdr(usr)).status_code == 403)

# --- administrador
r = c.get("/api/admin/clusters?eps=100&minpts=4", headers=hdr(adm))
check("clusters", r.status_code == 200 and len(r.get_json()) > 0)
check("densidad hex", len(c.get("/api/admin/densidad?lado=150", headers=hdr(adm)).get_json()) > 0)
a = c.get("/api/admin/area-influencia?radio=80", headers=hdr(adm)).get_json()
check("area de influencia", a["total_reportes"] > 0)
check("usuarios activos", len(c.get("/api/admin/usuarios-activos?limite=3", headers=hdr(adm)).get_json()) == 3)
rid = nuevo["id"]
check("cambiar estado", c.patch(f"/api/admin/reportes/{rid}/estado", headers=hdr(adm),
      json={"estado": "ASIGNADO", "nota": "Cuadrilla 2"}).status_code == 200)
check("mismo estado -> 400", c.patch(f"/api/admin/reportes/{rid}/estado", headers=hdr(adm),
      json={"estado": "ASIGNADO"}).status_code == 400)
h = c.get(f"/api/admin/reportes/{rid}/historial", headers=hdr(adm)).get_json()
check("historial con admin y nota", h[-1]["nota"] == "Cuadrilla 2" and h[-1]["admin"])
check("mover reporte", c.patch(f"/api/admin/reportes/{rid}/ubicacion", headers=hdr(adm),
      json={"lon": lon + 0.0003, "lat": lat}).status_code == 200)
check("mover fuera -> 400", c.patch(f"/api/admin/reportes/{rid}/ubicacion", headers=hdr(adm),
      json={"lon": -75.7, "lat": 6.1}).status_code == 400)
check("eliminar uno", c.delete(f"/api/admin/reportes/{rid}", headers=hdr(adm)).status_code == 200)
check("eliminar inexistente -> 404", c.delete(f"/api/admin/reportes/{rid}", headers=hdr(adm)).status_code == 404)
check("eliminar rango sin fechas -> 400", c.delete("/api/admin/reportes", headers=hdr(adm)).status_code == 400)
r = c.delete("/api/admin/reportes?desde=2000-01-01&hasta=2000-01-02", headers=hdr(adm))
check("eliminar por rango", r.status_code == 200 and r.get_json()["eliminados"] == 0)

print("\nRESULTADO:", "TODO OK" if fallos == 0 else f"{fallos} FALLAS")
sys.exit(1 if fallos else 0)
