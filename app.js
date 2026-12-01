const API_URL = 'http://localhost:5000/api';
const GEOSERVER_WMS = 'http://localhost:8082/geoserver/geoelectrico/wms';

let token = localStorage.getItem('geo_token') || null;
let usuarioActual = JSON.parse(localStorage.getItem('geo_user') || 'null');
let categoriasCache = [];
let mapa = null;
let marcadorNuevo = null;
let capaCluster = null;
let capaHeat = null;
let capaPuntos = null;
let paginaActual = 1;
let charts = {};

const COLORES_ESTADO = {
  RECIBIDO: '#dc3545',
  EN_REVISION: '#fd7e14',
  ASIGNADO: '#0d6efd',
  RESUELTO: '#198754',
  RECHAZADO: '#6c757d'
};

// =========================================================================
// PETICIONES A LA API
// =========================================================================
async function apiFetch(ruta, opciones = {}) {
  const headers = { 'Content-Type': 'application/json', ...(opciones.headers || {}) };
  if (token) headers['Authorization'] = `Bearer ${token}`;
  const res = await fetch(`${API_URL}${ruta}`, { ...opciones, headers });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) {
    if (res.status === 401 && token) cerrarSesion();
    throw new Error(data.error || `Error HTTP ${res.status}`);
  }
  return data;
}

// =========================================================================
// AUTENTICACIÓN
// =========================================================================
document.getElementById('form-login').addEventListener('submit', async (e) => {
  e.preventDefault();
  ocultarAlerta('auth-alert');
  try {
    const data = await apiFetch('/auth/login', {
      method: 'POST',
      body: JSON.stringify({
        email: document.getElementById('login-email').value,
        password: document.getElementById('login-pass').value
      })
    });
    iniciarSesionLocal(data);
  } catch (err) {
    mostrarAlerta('auth-alert', err.message);
  }
});

document.getElementById('form-registro').addEventListener('submit', async (e) => {
  e.preventDefault();
  ocultarAlerta('auth-alert');
  try {
    const data = await apiFetch('/auth/registro', {
      method: 'POST',
      body: JSON.stringify({
        nombre: document.getElementById('reg-nombre').value,
        email: document.getElementById('reg-email').value,
        password: document.getElementById('reg-pass').value
      })
    });
    iniciarSesionLocal(data);
  } catch (err) {
    mostrarAlerta('auth-alert', err.message);
  }
});

function iniciarSesionLocal(data) {
  token = data.token;
  usuarioActual = data.usuario;
  localStorage.setItem('geo_token', token);
  localStorage.setItem('geo_user', JSON.stringify(usuarioActual));
  arrancarAplicacion();
}

function cerrarSesion() {
  token = null;
  usuarioActual = null;
  localStorage.removeItem('geo_token');
  localStorage.removeItem('geo_user');
  location.reload();
}

document.getElementById('btn-logout').addEventListener('click', cerrarSesion);

// =========================================================================
// INICIALIZACIÓN DE LA APLICACIÓN
// =========================================================================
async function arrancarAplicacion() {
  document.getElementById('vista-auth').classList.add('d-none');
  document.getElementById('vista-app').classList.remove('d-none');
  document.getElementById('nav-usuario').textContent = usuarioActual.nombre;
  document.getElementById('nav-rol').textContent = usuarioActual.rol;
  if (usuarioActual.rol === 'ADMIN') {
    document.getElementById('btn-ir-admin').classList.remove('d-none');
  }

  inicializarMapa();
  await cargarCatalogos();
  await recargarTodo();
}

async function cargarCatalogos() {
  categoriasCache = await apiFetch('/categorias');
  const selFiltro = document.getElementById('filtro-categoria');
  const selForm = document.getElementById('rep-categoria');
  categoriasCache.forEach(c => {
    selFiltro.innerHTML += `<option value="${c.id}">${c.nombre}</option>`;
    selForm.innerHTML += `<option value="${c.id}" data-activo="${c.tipo_activo || ''}">${c.nombre}</option>`;
  });

  const barrios = await apiFetch('/barrios');
  const selBarrio = document.getElementById('filtro-barrio');
  barrios.forEach(b => {
    selBarrio.innerHTML += `<option value="${b}">${b}</option>`;
  });
}

// =========================================================================
// MAPA LEAFLET + WMS + CLÚSTER + HEATMAP
// =========================================================================
function inicializarMapa() {
  if (mapa) return;
  mapa = L.map('mapa-usuario').setView([6.2984, -75.5541], 15);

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

  const wmsActivos = L.tileLayer.wms(GEOSERVER_WMS, {
    layers: 'geoelectrico:transformador,geoelectrico:poste,geoelectrico:luminaria',
    format: 'image/png',
    transparent: true,
    version: '1.1.1'
  });

  capaCluster = L.markerClusterGroup();
  capaPuntos = L.layerGroup();
  mapa.addLayer(capaCluster);

  L.control.layers(
    { 'OpenStreetMap': osm },
    {
      'Límite Comuna 2 (WMS)': wmsComuna,
      'Redes Eléctricas (WMS)': wmsRedes,
      'Postes / Luminarias / Trafos (WMS)': wmsActivos
    }
  ).addTo(mapa);

  // Leyenda
  const leyenda = L.control({ position: 'bottomright' });
  leyenda.onAdd = () => {
    const div = L.DomUtil.create('div', 'leyenda-mapa');
    div.innerHTML = '<strong>Estado del Reporte</strong><br>' +
      Object.entries(COLORES_ESTADO).map(([k, v]) =>
        `<span class="leyenda-dot" style="background:${v}"></span>${k}<br>`
      ).join('');
    return div;
  };
  leyenda.addTo(mapa);

  // Clic en el mapa para ubicar reporte
  mapa.on('click', (e) => {
    const metodo = document.querySelector('input[name="metodo"]:checked').value;
    if (metodo === 'MAPA') {
      fijarPuntoReporte(e.latlng.lat, e.latlng.lng, true);
    }
  });
}

async function fijarPuntoReporte(lat, lon, buscarSnap = true, activoId = null, dirTexto = null) {
  document.getElementById('rep-lat').value = lat.toFixed(6);
  document.getElementById('rep-lon').value = lon.toFixed(6);
  document.getElementById('rep-activo-id').value = activoId || '';
  if (dirTexto) document.getElementById('input-direccion').value = dirTexto;

  if (marcadorNuevo) mapa.removeLayer(marcadorNuevo);
  marcadorNuevo = L.marker([lat, lon]).addTo(mapa)
    .bindPopup('Ubicación del nuevo reporte').openPopup();

  const snapBox = document.getElementById('snap-info');
  snapBox.classList.add('d-none');

  if (buscarSnap && !activoId) {
    const opt = document.getElementById('rep-categoria').selectedOptions[0];
    const tipoActivo = opt ? opt.dataset.activo : '';
    if (tipoActivo) {
      try {
        const cercano = await apiFetch(`/activos/cercano?tipo=${tipoActivo}&lon=${lon}&lat=${lat}&radio=35`);
        if (cercano) {
          document.getElementById('rep-activo-id').value = cercano.id;
          snapBox.innerHTML = `<i class="bi bi-magnet-fill"></i> Asociado automáticamente a <strong>${tipoActivo} ${cercano.codigo}</strong> (a ${cercano.distancia} m)`;
          snapBox.classList.remove('d-none');
        }
      } catch (_) {}
    }
  }
}

// =========================================================================
// 4 MÉTODOS DE INGRESO DE UBICACIÓN
// =========================================================================
document.querySelectorAll('input[name="metodo"]').forEach(radio => {
  radio.addEventListener('change', (e) => {
    ['box-mapa', 'box-gps', 'box-direccion', 'box-activo'].forEach(id =>
      document.getElementById(id).classList.add('d-none')
    );
    const val = e.target.value;
    if (val === 'MAPA') document.getElementById('box-mapa').classList.remove('d-none');
    if (val === 'GPS') document.getElementById('box-gps').classList.remove('d-none');
    if (val === 'DIRECCION') document.getElementById('box-direccion').classList.remove('d-none');
    if (val === 'ACTIVO') document.getElementById('box-activo').classList.remove('d-none');
  });
});

// Método 2: GPS del navegador
document.getElementById('btn-usar-gps').addEventListener('click', () => {
  if (!navigator.geolocation) {
    return mostrarAlerta('rep-alert', 'Tu navegador no soporta geolocalización GPS.', 'danger');
  }
  navigator.geolocation.getCurrentPosition(
    (pos) => {
      const { latitude, longitude } = pos.coords;
      mapa.setView([latitude, longitude], 17);
      fijarPuntoReporte(latitude, longitude, true);
    },
    () => mostrarAlerta('rep-alert', 'No se pudo obtener la ubicación GPS. Verifica los permisos.', 'danger')
  );
});

// Método 3: Geocodificación de dirección (Nominatim OpenStreetMap)
document.getElementById('btn-geocodificar').addEventListener('click', async () => {
  const dir = document.getElementById('input-direccion').value.trim();
  if (!dir) return;
  try {
    const url = `https://nominatim.openstreetmap.org/search?format=json&q=${encodeURIComponent(dir + ', Medellín, Colombia')}&limit=1`;
    const res = await fetch(url);
    const datos = await res.json();
    if (!datos.length) {
      return mostrarAlerta('rep-alert', 'No se encontró esa dirección en Medellín.', 'warning');
    }
    const lat = parseFloat(datos[0].lat);
    const lon = parseFloat(datos[0].lon);
    mapa.setView([lat, lon], 17);
    fijarPuntoReporte(lat, lon, true, null, dir);
  } catch (_) {
    mostrarAlerta('rep-alert', 'Error al geocodificar la dirección.', 'danger');
  }
});

// Método 4: Búsqueda de Activo (Luminaria / Poste / Transformador)
let timerActivo = null;
document.getElementById('input-buscar-activo').addEventListener('input', (e) => {
  clearTimeout(timerActivo);
  const q = e.target.value.trim();
  const sel = document.getElementById('select-resultados-activo');
  if (q.length < 2) {
    sel.classList.add('d-none');
    return;
  }
  timerActivo = setTimeout(async () => {
    const tipo = document.getElementById('select-tipo-activo').value;
    try {
      const items = await apiFetch(`/activos?tipo=${tipo}&q=${encodeURIComponent(q)}`);
      sel.innerHTML = '<option value="">-- Selecciona un activo --</option>' +
        items.map(i => `<option value="${i.id}" data-lat="${i.lat}" data-lon="${i.lon}">${i.codigo} - ${i.direccion || 'Sin dirección'}</option>`).join('');
      sel.classList.remove('d-none');
    } catch (_) {}
  }, 300);
});

document.getElementById('select-resultados-activo').addEventListener('change', (e) => {
  const opt = e.target.selectedOptions[0];
  if (!opt || !opt.value) return;
  const lat = parseFloat(opt.dataset.lat);
  const lon = parseFloat(opt.dataset.lon);
  mapa.setView([lat, lon], 18);
  fijarPuntoReporte(lat, lon, false, parseInt(opt.value));
});

// Envío del formulario de reporte
document.getElementById('form-reporte').addEventListener('submit', async (e) => {
  e.preventDefault();
  ocultarAlerta('rep-alert');
  const lat = parseFloat(document.getElementById('rep-lat').value);
  const lon = parseFloat(document.getElementById('rep-lon').value);
  if (isNaN(lat) || isNaN(lon)) {
    return mostrarAlerta('rep-alert', 'Primero selecciona una ubicación en el mapa o mediante GPS/Dirección/Activo.', 'warning');
  }

  const payload = {
    categoria_id: parseInt(document.getElementById('rep-categoria').value),
    severidad: parseInt(document.getElementById('rep-severidad').value),
    metodo_ingreso: document.querySelector('input[name="metodo"]:checked').value,
    lat,
    lon,
    descripcion: document.getElementById('rep-descripcion').value.trim(),
    direccion_texto: document.getElementById('input-direccion').value.trim() || null,
    activo_id: document.getElementById('rep-activo-id').value ? parseInt(document.getElementById('rep-activo-id').value) : null
  };

  try {
    const creado = await apiFetch('/reportes', {
      method: 'POST',
      body: JSON.stringify(payload)
    });
    mostrarAlerta('rep-alert', `¡Reporte #${creado.id} registrado en barrio ${creado.barrio || 'Santa Cruz'}!`, 'success');
    document.getElementById('form-reporte').reset();
    document.getElementById('snap-info').classList.add('d-none');
    if (marcadorNuevo) { mapa.removeLayer(marcadorNuevo); marcadorNuevo = null; }
    await recargarTodo();
  } catch (err) {
    mostrarAlerta('rep-alert', err.message, 'danger');
  }
});

// =========================================================================
// CARGA DE MAPA, TABLA Y GRÁFICOS CON FILTROS
// =========================================================================
function obtenerQueryFiltros() {
  const p = new URLSearchParams();
  const desde = document.getElementById('filtro-desde').value;
  const hasta = document.getElementById('filtro-hasta').value;
  const cat = document.getElementById('filtro-categoria').value;
  const est = document.getElementById('filtro-estado').value;
  const bar = document.getElementById('filtro-barrio').value;
  const mios = document.getElementById('filtro-mios').checked;
  if (desde) p.set('desde', desde);
  if (hasta) p.set('hasta', hasta);
  if (cat) p.set('categoria', cat);
  if (est) p.set('estado', est);
  if (bar) p.set('barrio', bar);
  if (mios) p.set('mios', '1');
  return p;
}

async function recargarTodo() {
  await Promise.all([cargarReportesMapa(), cargarTabla(), cargarGraficos()]);
}

async function cargarReportesMapa() {
  const q = obtenerQueryFiltros().toString();
  const gj = await apiFetch(`/reportes?${q}`);

  capaCluster.clearLayers();
  capaPuntos.clearLayers();
  if (capaHeat) { mapa.removeLayer(capaHeat); capaHeat = null; }

  const heatPoints = [];

  L.geoJSON(gj, {
    pointToLayer: (feat, latlng) => {
      const props = feat.properties;
      heatPoints.push([latlng.lat, latlng.lng, props.severidad * 0.4]);
      const color = COLORES_ESTADO[props.estado] || '#0d6efd';
      const marker = L.circleMarker(latlng, {
        radius: 7,
        fillColor: color,
        color: '#fff',
        weight: 1.5,
        fillOpacity: 0.9
      });
      marker.bindPopup(`
        <strong>Reporte #${props.id}</strong><br>
        <b>Categoría:</b> ${props.categoria}<br>
        <b>Estado:</b> ${props.estado} | <b>Sev:</b> ${props.severidad}<br>
        <b>Barrio:</b> ${props.barrio || 'N/D'}<br>
        <small>${props.descripcion || ''}</small>
      `);
      capaCluster.addLayer(marker);
      capaPuntos.addLayer(marker);
      return marker;
    }
  });

  if (document.getElementById('toggle-heat').checked && heatPoints.length) {
    capaHeat = L.heatLayer(heatPoints, { radius: 25, blur: 15 }).addTo(mapa);
  }
}

document.getElementById('toggle-cluster').addEventListener('change', (e) => {
  if (e.target.checked) {
    mapa.removeLayer(capaPuntos);
    mapa.addLayer(capaCluster);
  } else {
    mapa.removeLayer(capaCluster);
    mapa.addLayer(capaPuntos);
  }
});

document.getElementById('toggle-heat').addEventListener('change', cargarReportesMapa);

// Tabla paginada
async function cargarTabla() {
  const p = obtenerQueryFiltros();
  p.set('pagina', paginaActual);
  p.set('por_pagina', 10);
  p.set('orden', document.getElementById('tabla-orden').value);
  const buscar = document.getElementById('tabla-buscar').value.trim();
  if (buscar) p.set('q', buscar);

  const res = await apiFetch(`/reportes/lista?${p.toString()}`);
  document.getElementById('tabla-total').textContent = res.total;
  const totalPags = Math.max(1, Math.ceil(res.total / res.por_pagina));
  document.getElementById('paginacion-info').textContent = `Página ${res.pagina} de ${totalPags}`;
  document.getElementById('btn-prev-pag').disabled = res.pagina <= 1;
  document.getElementById('btn-next-pag').disabled = res.pagina >= totalPags;

  const tbody = document.getElementById('tabla-body');
  tbody.innerHTML = res.datos.map(r => `
    <tr>
      <td><strong>#${r.id}</strong></td>
      <td>${new Date(r.created_at).toLocaleDateString()}</td>
      <td>${r.categoria}</td>
      <td>${r.barrio || '-'}</td>
      <td><span class="badge badge-sev-${r.severidad}">Sev ${r.severidad}</span></td>
      <td><span class="badge" style="background:${COLORES_ESTADO[r.estado]}">${r.estado}</span></td>
      <td><span class="badge bg-secondary">${r.metodo_ingreso}</span></td>
      <td class="text-truncate" style="max-width:200px;" title="${r.descripcion || ''}">${r.descripcion || '-'}</td>
      <td>
        <button class="btn btn-sm btn-outline-primary py-0" onclick="centrarEnReporte(${r.lat}, ${r.lon})">
          <i class="bi bi-eye"></i>
        </button>
      </td>
    </tr>
  `).join('');
}

window.centrarEnReporte = (lat, lon) => {
  mapa.setView([lat, lon], 18);
  window.scrollTo({ top: 0, behavior: 'smooth' });
};

document.getElementById('btn-prev-pag').addEventListener('click', () => { if (paginaActual > 1) { paginaActual--; cargarTabla(); } });
document.getElementById('btn-next-pag').addEventListener('click', () => { paginaActual++; cargarTabla(); });
document.getElementById('tabla-orden').addEventListener('change', () => { paginaActual = 1; cargarTabla(); });
document.getElementById('tabla-buscar').addEventListener('input', () => { paginaActual = 1; cargarTabla(); });
document.getElementById('btn-aplicar-filtros').addEventListener('click', () => { paginaActual = 1; recargarTodo(); });

// Gráficos Chart.js
async function cargarGraficos() {
  const p = new URLSearchParams();
  const desde = document.getElementById('filtro-desde').value;
  const hasta = document.getElementById('filtro-hasta').value;
  if (desde) p.set('desde', desde);
  if (hasta) p.set('hasta', hasta);
  const q = p.toString();

  const [porCat, porEst, tendencia] = await Promise.all([
    apiFetch(`/stats/categoria?${q}`),
    apiFetch(`/stats/estado?${q}`),
    apiFetch(`/stats/tendencia?periodo=${document.getElementById('select-periodo').value}&${q}`)
  ]);

  renderChart('chart-categoria', 'bar',
    porCat.map(x => x.categoria),
    porCat.map(x => x.total),
    'Reportes', '#0d6efd'
  );

  renderChart('chart-estado', 'doughnut',
    porEst.map(x => x.estado),
    porEst.map(x => x.total),
    'Estado',
    porEst.map(x => COLORES_ESTADO[x.estado] || '#6c757d')
  );

  renderChart('chart-tendencia', 'line',
    tendencia.map(x => x.periodo),
    tendencia.map(x => x.total),
    'Reportes en el tiempo', '#198754'
  );
}

document.getElementById('select-periodo').addEventListener('change', cargarGraficos);

function renderChart(canvasId, type, labels, data, label, colors) {
  if (charts[canvasId]) charts[canvasId].destroy();
  charts[canvasId] = new Chart(document.getElementById(canvasId), {
    type,
    data: {
      labels,
      datasets: [{
        label,
        data,
        backgroundColor: colors,
        borderColor: type === 'line' ? colors : '#fff',
        tension: 0.3,
        fill: type === 'line'
      }]
    },
    options: {
      responsive: true,
      maintainAspectRatio: false,
      plugins: { legend: { display: type === 'doughnut', position: 'bottom' } }
    }
  });
}

// Utilidades de alertas
function mostrarAlerta(id, msg, tipo = 'danger') {
  const el = document.getElementById(id);
  el.className = `alert alert-${tipo} py-2 small`;
  el.textContent = msg;
  el.classList.remove('d-none');
}
function ocultarAlerta(id) {
  document.getElementById(id).classList.add('d-none');
}

// Auto-inicio si ya hay sesión guardada
if (token && usuarioActual) {
  arrancarAplicacion();
}