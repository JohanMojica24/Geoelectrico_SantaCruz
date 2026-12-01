const API_URL = 'http://localhost:5000/api';
const GEOSERVER_WMS = 'http://localhost:8082/geoserver/geoelectrico/wms';

const token = localStorage.getItem('geo_token');
const usuarioActual = JSON.parse(localStorage.getItem('geo_user') || 'null');

// Verificar que tenga sesión y sea ADMIN
if (!token || !usuarioActual || usuarioActual.rol !== 'ADMIN') {
  alert('Acceso exclusivo para administradores. Inicia sesión con admin@geo.co');
  window.location.href = 'index.html';
}

document.getElementById('nav-admin-nombre').textContent = usuarioActual.nombre;
document.getElementById('btn-logout').addEventListener('click', () => {
  localStorage.removeItem('geo_token');
  localStorage.removeItem('geo_user');
  window.location.href = 'index.html';
});

const COLORES_ESTADO = {
  RECIBIDO: '#dc3545',
  EN_REVISION: '#fd7e14',
  ASIGNADO: '#0d6efd',
  RESUELTO: '#198754',
  RECHAZADO: '#6c757d'
};

let mapa = null;
let capaMarcadores = null;
let capaClusters = null;
let capaDensidad = null;
let capaBuffer = null;
let paginaActual = 1;
let reporteSeleccionadoId = null;

// =========================================================================
// PETICIONES API
// =========================================================================
async function apiFetch(ruta, opciones = {}) {
  const headers = {
    'Content-Type': 'application/json',
    'Authorization': `Bearer ${token}`,
    ...(opciones.headers || {})
  };
  const res = await fetch(`${API_URL}${ruta}`, { ...opciones, headers });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(data.error || `Error HTTP ${res.status}`);
  return data;
}

function mostrarAlerta(msg, tipo = 'success') {
  const el = document.getElementById('admin-alert');
  el.className = `alert alert-${tipo} py-2 small`;
  el.textContent = msg;
  el.classList.remove('d-none');
  setTimeout(() => el.classList.add('d-none'), 5000);
}

// =========================================================================
// INICIALIZACIÓN
// =========================================================================
async function iniciarAdmin() {
  inicializarMapa();
  const barrios = await apiFetch('/barrios');
  const selBarrio = document.getElementById('adm-barrio');
  barrios.forEach(b => {
    selBarrio.innerHTML += `<option value="${b}">${b}</option>`;
  });
  await recargarTodo();
}

function inicializarMapa() {
  mapa = L.map('mapa-admin').setView([6.2984, -75.5541], 15);

  const osm = L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', {
    maxZoom: 19,
    attribution: '&copy; OpenStreetMap'
  }).addTo(mapa);

  const wmsComuna = L.tileLayer.wms(GEOSERVER_WMS, {
    layers: 'geoelectrico:comuna',
    format: 'image/png',
    transparent: true,
    version: '1.1.1'
  }).addTo(mapa);

  const wmsRedes = L.tileLayer.wms(GEOSERVER_WMS, {
    layers: 'geoelectrico:red_media,geoelectrico:red_baja',
    format: 'image/png',
    transparent: true,
    version: '1.1.1'
  }).addTo(mapa);

  capaMarcadores = L.layerGroup().addTo(mapa);
  capaClusters = L.layerGroup().addTo(mapa);
  capaDensidad = L.layerGroup().addTo(mapa);
  capaBuffer = L.layerGroup().addTo(mapa);

  L.control.layers(
    { 'OpenStreetMap': osm },
    {
      'Límite Comuna 2 (WMS)': wmsComuna,
      'Redes Eléctricas (WMS)': wmsRedes,
      'Reportes Arrastrables': capaMarcadores
    }
  ).addTo(mapa);
}

function obtenerFiltros() {
  const p = new URLSearchParams();
  const desde = document.getElementById('adm-desde').value;
  const hasta = document.getElementById('adm-hasta').value;
  const estado = document.getElementById('adm-estado').value;
  const barrio = document.getElementById('adm-barrio').value;
  if (desde) p.set('desde', desde);
  if (hasta) p.set('hasta', hasta);
  if (estado) p.set('estado', estado);
  if (barrio) p.set('barrio', barrio);
  return p;
}

async function recargarTodo() {
  await Promise.all([
    cargarMapaReportes(),
    cargarTablaReportes(),
    cargarUsuariosActivos(),
    actualizarCapasEspaciales()
  ]);
}

// =========================================================================
// MAPA OPERATIVO (CON MARCADORES ARRASTRABLES PARA REUBICAR)
// =========================================================================
function crearIconoEstado(estado) {
  const color = COLORES_ESTADO[estado] || '#0d6efd';
  return L.divIcon({
    className: 'custom-pin',
    html: `<div style="background:${color};width:14px;height:14px;border-radius:50%;border:2px solid #fff;box-shadow:0 1px 4px rgba(0,0,0,0.5);"></div>`,
    iconSize: [14, 14],
    iconAnchor: [7, 7]
  });
}

async function cargarMapaReportes() {
  const q = obtenerFiltros().toString();
  const gj = await apiFetch(`/reportes?${q}`);
  capaMarcadores.clearLayers();

  const features = gj.features || [];
  document.getElementById('badge-conteo-mapa').textContent = `${features.length} reportes visibles`;

  features.forEach(f => {
    const [lon, lat] = f.geometry.coordinates;
    const props = f.properties;
    const marker = L.marker([lat, lon], {
      icon: crearIconoEstado(props.estado),
      draggable: true
    });

    marker.bindTooltip(`#${props.id} - ${props.categoria} (${props.estado})`);

    marker.on('click', () => seleccionarReporte(props.id));

    // Reubicar al soltar el marcador (dragend)
    marker.on('dragend', async (e) => {
      const nuevaPos = e.target.getLatLng();
      try {
        await apiFetch(`/admin/reportes/${props.id}/ubicacion`, {
          method: 'PATCH',
          body: JSON.stringify({ lon: nuevaPos.lng, lat: nuevaPos.lat })
        });
        mostrarAlerta(`Reporte #${props.id} reubicado correctamente.`);
        if (reporteSeleccionadoId === props.id) seleccionarReporte(props.id);
        cargarTablaReportes();
      } catch (err) {
        mostrarAlerta(`No se pudo mover el reporte: ${err.message}`, 'danger');
        cargarMapaReportes();
      }
    });

    capaMarcadores.addLayer(marker);
  });
}

// =========================================================================
// ANÁLISIS ESPACIALES (CLUSTERS DBSCAN, DENSIDAD HEXAGONAL, BUFFER)
// =========================================================================
async function actualizarCapasEspaciales() {
  capaClusters.clearLayers();
  capaDensidad.clearLayers();
  capaBuffer.clearLayers();

  const pFechas = new URLSearchParams();
  const desde = document.getElementById('adm-desde').value;
  const hasta = document.getElementById('adm-hasta').value;
  if (desde) pFechas.set('desde', desde);
  if (hasta) pFechas.set('hasta', hasta);
  const qFechas = pFechas.toString();

  // 1. Clústeres DBSCAN
  if (document.getElementById('chk-clusters').checked) {
    const eps = document.getElementById('param-eps').value;
    const minpts = document.getElementById('param-minpts').value;
    const clusters = await apiFetch(`/admin/clusters?eps=${eps}&minpts=${minpts}&${qFechas}`);
    const coloresCluster = ['#e6194b', '#3cb44b', '#ffe119', '#4363d8', '#f58231', '#911eb4', '#42d4f4', '#f032e6'];

    clusters.forEach((c, idx) => {
      const geom = typeof c.geom === 'string' ? JSON.parse(c.geom) : c.geom;
      if (!geom) return;
      const color = coloresCluster[idx % coloresCluster.length];
      L.geoJSON(geom, {
        style: { color, fillColor: color, fillOpacity: 0.25, weight: 2 }
      }).bindPopup(`<strong>Clúster #${c.cluster_id}</strong><br>Total reportes agrupados: <b>${c.total}</b>`)
        .addTo(capaClusters);
    });
  }

  // 2. Densidad Hexagonal
  if (document.getElementById('chk-densidad').checked) {
    const lado = document.getElementById('param-lado').value;
    const hexes = await apiFetch(`/admin/densidad?lado=${lado}&${qFechas}`);
    const maxVal = Math.max(1, ...hexes.map(h => h.total));

    hexes.forEach(h => {
      const geom = typeof h.geom === 'string' ? JSON.parse(h.geom) : h.geom;
      if (!geom) return;
      const ratio = h.total / maxVal;
      const fill = ratio > 0.7 ? '#800026' : ratio > 0.4 ? '#e31a1c' : ratio > 0.2 ? '#fd8d3c' : '#fed976';
      L.geoJSON(geom, {
        style: { color: '#555', weight: 0.8, fillColor: fill, fillOpacity: 0.55 }
      }).bindPopup(`<strong>Celda Hexagonal</strong><br>Reportes en celda: <b>${h.total}</b>`)
        .addTo(capaDensidad);
    });
  }

  // 3. Área de Influencia (Buffer)
  if (document.getElementById('chk-buffer').checked) {
    const radio = document.getElementById('param-radio').value;
    const area = await apiFetch(`/admin/area-influencia?radio=${radio}&${qFechas}`);
    const geom = typeof area.geom === 'string' ? JSON.parse(area.geom) : area.geom;
    if (geom) {
      L.geoJSON(geom, {
        style: { color: '#0dcaf0', fillColor: '#0dcaf0', fillOpacity: 0.2, weight: 2, dashArray: '5,5' }
      }).bindPopup(`<strong>Área de Influencia (${radio} m)</strong><br>Área total cubierta: <b>${Math.round(area.area_m2 || 0)} m²</b>`)
        .addTo(capaBuffer);
    }
  }
}

['chk-clusters', 'chk-densidad', 'chk-buffer'].forEach(id =>
  document.getElementById(id).addEventListener('change', actualizarCapasEspaciales)
);
document.getElementById('btn-recalc-espacial').addEventListener('click', actualizarCapasEspaciales);

// =========================================================================
// GESTIÓN DE REPORTE INDIVIDUAL (ESTADO, HISTORIAL, ELIMINAR)
// =========================================================================
async function seleccionarReporte(id) {
  reporteSeleccionadoId = id;
  const rep = await apiFetch(`/reportes/${id}`);
  const hist = await apiFetch(`/admin/reportes/${id}/historial`);

  document.getElementById('sin-seleccion').classList.add('d-none');
  document.getElementById('panel-edicion').classList.remove('d-none');
  document.getElementById('edit-id').textContent = rep.id;
  document.getElementById('edit-info').innerHTML = `
    <b>Categoría:</b> ${rep.categoria} | <b>Barrio:</b> ${rep.barrio || 'N/D'}<br>
    <b>Reportado por:</b> ${rep.usuario} (${new Date(rep.created_at).toLocaleDateString()})<br>
    <b>Descripción:</b> ${rep.descripcion || 'Sin descripción'}
  `;
  document.getElementById('edit-nuevo-estado').value = rep.estado;
  document.getElementById('edit-nota').value = '';

  const ul = document.getElementById('edit-historial');
  ul.innerHTML = hist.length
    ? hist.map(h => `
        <li class="list-group-item py-1 px-2">
          <strong>${h.estado_anterior || 'INICIO'} &rarr; ${h.estado_nuevo}</strong>
          <span class="text-muted float-end">${new Date(h.fecha).toLocaleDateString()}</span><br>
          <small class="text-muted">${h.admin ? 'Por: ' + h.admin + ' - ' : ''}${h.nota || ''}</small>
        </li>
      `).join('')
    : '<li class="list-group-item text-muted">Sin cambios registrados</li>';

  mapa.setView([rep.lat, rep.lon], 17);
}

window.seleccionarReporte = seleccionarReporte;

document.getElementById('form-cambiar-estado').addEventListener('submit', async (e) => {
  e.preventDefault();
  if (!reporteSeleccionadoId) return;
  try {
    await apiFetch(`/admin/reportes/${reporteSeleccionadoId}/estado`, {
      method: 'PATCH',
      body: JSON.stringify({
        estado: document.getElementById('edit-nuevo-estado').value,
        nota: document.getElementById('edit-nota').value.trim()
      })
    });
    mostrarAlerta(`Estado del reporte #${reporteSeleccionadoId} actualizado.`);
    await seleccionarReporte(reporteSeleccionadoId);
    await recargarTodo();
  } catch (err) {
    mostrarAlerta(err.message, 'danger');
  }
});

document.getElementById('btn-eliminar-uno').addEventListener('click', async () => {
  if (!reporteSeleccionadoId) return;
  if (!confirm(`¿Seguro que deseas eliminar permanentemente el reporte #${reporteSeleccionadoId}?`)) return;
  try {
    await apiFetch(`/admin/reportes/${reporteSeleccionadoId}`, { method: 'DELETE' });
    mostrarAlerta(`Reporte #${reporteSeleccionadoId} eliminado.`, 'warning');
    reporteSeleccionadoId = null;
    document.getElementById('panel-edicion').classList.add('d-none');
    document.getElementById('sin-seleccion').classList.remove('d-none');
    await recargarTodo();
  } catch (err) {
    mostrarAlerta(err.message, 'danger');
  }
});

document.getElementById('btn-eliminar-rango').addEventListener('click', async () => {
  const desde = document.getElementById('adm-desde').value;
  const hasta = document.getElementById('adm-hasta').value;
  if (!desde || !hasta) {
    return mostrarAlerta('Selecciona las fechas "Desde" y "Hasta" en la barra superior antes de eliminar por rango.', 'warning');
  }
  if (!confirm(`¡ATENCIÓN! Se eliminarán TODOS los reportes entre ${desde} y ${hasta}. ¿Continuar?`)) return;
  try {
    const res = await apiFetch(`/admin/reportes?desde=${desde}&hasta=${hasta}`, { method: 'DELETE' });
    mostrarAlerta(`Se eliminaron ${res.eliminados} reportes en el rango indicado.`, 'warning');
    await recargarTodo();
  } catch (err) {
    mostrarAlerta(err.message, 'danger');
  }
});

// =========================================================================
// TABLA DE GESTIÓN Y RANKING DE USUARIOS ACTIVOS
// =========================================================================
async function cargarTablaReportes() {
  const p = obtenerFiltros();
  p.set('pagina', paginaActual);
  p.set('por_pagina', 10);
  const q = document.getElementById('adm-buscar').value.trim();
  if (q) p.set('q', q);

  const res = await apiFetch(`/reportes/lista?${p.toString()}`);
  document.getElementById('adm-total-tabla').textContent = res.total;
  const totalPags = Math.max(1, Math.ceil(res.total / res.por_pagina));
  document.getElementById('adm-pag-info').textContent = `Página ${res.pagina} de ${totalPags}`;
  document.getElementById('adm-prev').disabled = res.pagina <= 1;
  document.getElementById('adm-next').disabled = res.pagina >= totalPags;

  document.getElementById('adm-tabla-body').innerHTML = res.datos.map(r => `
    <tr>
      <td><strong>#${r.id}</strong></td>
      <td>${new Date(r.created_at).toLocaleDateString()}</td>
      <td>${r.categoria}</td>
      <td>${r.barrio || '-'}</td>
      <td>${r.usuario}</td>
      <td><span class="badge badge-sev-${r.severidad}">Sev ${r.severidad}</span></td>
      <td><span class="badge" style="background:${COLORES_ESTADO[r.estado]}">${r.estado}</span></td>
      <td>
        <button class="btn btn-sm btn-outline-dark py-0" onclick="seleccionarReporte(${r.id})">
          Gestionar
        </button>
      </td>
    </tr>
  `).join('');
}

async function cargarUsuariosActivos() {
  const p = new URLSearchParams({ limite: 10 });
  const desde = document.getElementById('adm-desde').value;
  const hasta = document.getElementById('adm-hasta').value;
  if (desde) p.set('desde', desde);
  if (hasta) p.set('hasta', hasta);

  const lista = await apiFetch(`/admin/usuarios-activos?${p.toString()}`);
  document.getElementById('tabla-usuarios-activos').innerHTML = lista.map((u, idx) => `
    <tr>
      <td><strong>${idx + 1}</strong></td>
      <td>${u.nombre}<br><small class="text-muted">${u.email}</small></td>
      <td class="text-end"><span class="badge bg-primary rounded-pill">${u.total ?? u.reportes ?? u.cantidad ?? 0}</span></td>
    </tr>
  `).join('');
}
document.getElementById('btn-despachar-cuadrilla').addEventListener('click', async () => {
  if (!reporteSeleccionadoId) return;
  try {
    const res = await apiFetch(`/admin/reportes/${reporteSeleccionadoId}/despachar`, { method: 'POST' });
    mostrarAlerta(`¡${res.cuadrilla} despachada (a ${res.distancia_m} m)! El reporte pasó a ASIGNADO.`);
    document.getElementById('chk-cuadrillas').checked = true;
    document.getElementById('chk-cuadrillas').dispatchEvent(new Event('change'));
    await seleccionarReporte(reporteSeleccionadoId);
    await recargarTodo();
  } catch (err) {
    mostrarAlerta(err.message, 'danger');
  }
});

document.getElementById('btn-adm-filtrar').addEventListener('click', () => { paginaActual = 1; recargarTodo(); });
document.getElementById('adm-prev').addEventListener('click', () => { if (paginaActual > 1) { paginaActual--; cargarTablaReportes(); } });
document.getElementById('adm-next').addEventListener('click', () => { paginaActual++; cargarTablaReportes(); });
document.getElementById('adm-buscar').addEventListener('input', () => { paginaActual = 1; cargarTablaReportes(); });

// =========================================================================
// CUADRILLAS EN TIEMPO REAL (MQTT + TILE38)
// =========================================================================
const capaCuadrillas = L.layerGroup();
let geocercaVisual = null;
let timerCuadrillas = null;

async function actualizarCuadrillasRT() {
  if (!document.getElementById('chk-cuadrillas').checked) return;
  const lista = await apiFetch('/admin/cuadrillas');
  capaCuadrillas.clearLayers();

  lista.forEach(c => {
    const color = c.en_geocerca ? '#dc3545' : '#198754';
    const icono = L.divIcon({
      className: 'truck-pin',
      html: `<div style="background:${color};color:#fff;padding:2px 6px;border-radius:12px;font-size:11px;font-weight:bold;border:2px solid #fff;box-shadow:0 2px 5px rgba(0,0,0,0.5);white-space:nowrap;">🚐 ${c.id}</div>`
    });
    L.marker([c.lat, c.lon], { icon: icono })
      .bindPopup(`<strong>${c.id}</strong><br>Estado: ${c.en_geocerca ? '<span class="text-danger fw-bold">EN ZONA CRÍTICA (Geocerca)</span>' : 'En patrullaje'}`)
      .addTo(capaCuadrillas);
  });
}

document.getElementById('chk-cuadrillas').addEventListener('change', (e) => {
  if (e.target.checked) {
    capaCuadrillas.addTo(mapa);
    geocercaVisual = L.circle([6.2984, -75.5541], {
      radius: 180, color: '#dc3545', fillColor: '#dc3545', fillOpacity: 0.1, dashArray: '4,4'
    }).bindTooltip('Geocerca Tile38 (180m)').addTo(mapa);
    actualizarCuadrillasRT();
    timerCuadrillas = setInterval(actualizarCuadrillasRT, 2500);
  } else {
    clearInterval(timerCuadrillas);
    mapa.removeLayer(capaCuadrillas);
    if (geocercaVisual) mapa.removeLayer(geocercaVisual);
  }
});
iniciarAdmin();