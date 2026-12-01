"""
Módulo de tiempo real: MQTT (Mosquitto) + Geocercas y Despacho (Tile38)
"""
import json
import math
import threading
import time
import paho.mqtt.client as mqtt
import redis

MQTT_HOST = "localhost"
MQTT_PORT = 1883
TOPIC = "epm/santacruz/cuadrillas"

t38 = redis.Redis(host="localhost", port=9851, decode_responses=True)

CUADRILLAS = [
    {"id": "Cuadrilla-Norte", "lat": 6.3025, "lon": -75.5535, "base_lat": 6.3025, "base_lon": -75.5535, "radio": 0.0022, "ang": 0.0},
    {"id": "Cuadrilla-Centro", "lat": 6.2984, "lon": -75.5541, "base_lat": 6.2984, "base_lon": -75.5541, "radio": 0.0020, "ang": 2.1},
    {"id": "Cuadrilla-Sur", "lat": 6.2940, "lon": -75.5555, "base_lat": 6.2940, "base_lon": -75.5555, "radio": 0.0018, "ang": 4.2},
]


def configurar_geocerca():
    t38.execute_command(
        "SETCHAN", "alerta_foco_santacruz",
        "NEARBY", "cuadrillas", "FENCE", "DETECT", "enter,exit",
        "POINT", 6.2984, -75.5541, 180
    )


def on_message(client, userdata, msg):
    try:
        data = json.loads(msg.payload.decode())
        cid = data["id"]
        lat, lon = float(data["lat"]), float(data["lon"])
        t38.execute_command("SET", "cuadrillas", cid, "FIELD", "estado", data.get("estado", "PATRULLA"), "POINT", lat, lon)
        cercanos = t38.execute_command("NEARBY", "cuadrillas", "IDS", "POINT", 6.2984, -75.5541, 180)
        en_zona = cid in (cercanos[1] if len(cercanos) > 1 else [])
        t38.execute_command("SET", "cuadrillas", cid, "FIELD", "en_geocerca", 1 if en_zona else 0, "POINT", lat, lon)
    except Exception as e:
        print("Error procesando telemetría:", e)


def obtener_destino(cid):
    try:
        res = t38.execute_command("GET", "destinos", cid, "WITHFIELDS")
        if not res or len(res) < 1:
            return None
        geom = json.loads(res[0])
        rep_id = None
        if len(res) > 1 and isinstance(res[1], list):
            for i in range(0, len(res[1]), 2):
                if res[1][i] == "reporte_id":
                    rep_id = res[1][i + 1]
        return {"lon": geom["coordinates"][0], "lat": geom["coordinates"][1], "reporte_id": rep_id}
    except Exception:
        return None


def iniciar_simulador():
    configurar_geocerca()
    pub = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
    pub.connect(MQTT_HOST, MQTT_PORT, 60)
    pub.loop_start()
    print("Simulador MQTT -> Tile38 con despacho activo en tópico:", TOPIC)
    while True:
        for c in CUADRILLAS:
            dest = obtener_destino(c["id"])
            if dest:
                # Moverse hacia el reporte asignado
                dlat = dest["lat"] - c["lat"]
                dlon = dest["lon"] - c["lon"]
                dist = math.hypot(dlat, dlon)
                if dist > 0.00015:
                    c["lat"] += (dlat / dist) * 0.00025
                    c["lon"] += (dlon / dist) * 0.00025
                    estado = f"EN_CAMINO_REP_{dest['reporte_id']}"
                else:
                    c["lat"], c["lon"] = dest["lat"], dest["lon"]
                    estado = f"ATENDIENDO_REP_{dest['reporte_id']}"
            else:
                # Patrullaje circular normal
                c["ang"] += 0.16
                c["lat"] = c["base_lat"] + math.sin(c["ang"]) * c["radio"]
                c["lon"] = c["base_lon"] + math.cos(c["ang"]) * c["radio"]
                estado = "PATRULLA"

            payload = json.dumps({
                "id": c["id"],
                "lat": round(c["lat"], 6),
                "lon": round(c["lon"], 6),
                "estado": estado
            })
            pub.publish(TOPIC, payload)
        time.sleep(2)


if __name__ == "__main__":
    sub = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
    sub.on_message = on_message
    sub.connect(MQTT_HOST, MQTT_PORT, 60)
    sub.subscribe(TOPIC)
    threading.Thread(target=iniciar_simulador, daemon=True).start()
    sub.loop_forever()