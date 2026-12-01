const myMap = L.map("mapid").setView([3.42335,-76.52086], 13);

const tileUrl = "https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png";
const attribution =
  '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors, Coded by coder\'s gyan with ❤️';
const tileLayer = L.tileLayer(tileUrl, { attribution });
tileLayer.addTo(myMap);

var marker = L.marker([3.42335,-76.52086]).addTo(myMap);

var wmsLayer = L.tileLayer.wms('http://ws-idesc.cali.gov.co:8081/geoserver/wms?service=WMS&version=1.1.0', 
	{
		layers: 'idesc:mc_comunas',
		attribution: 'Creditos de la capa',
		format: 'image/png',
		transparent: true
	});

wmsLayer.addTo(myMap);

const sitiosInteres = [
 {
    ID: 1,
    name: "Uivalle",
    type: "ciudad",
    country: "test",
    region: "test",
    lon: -76.52086,
    lat: 3.42335,
    description: "test",
    recommendations: 0,
  },
  {
    ID: 2,
    name: "Londres",
    type: "ciudad",
    country: "test",
    region: "test",
    lon: 1,
    lat: 1,
    description: "test",
    recommendations: 0,
  },
  {
    ID: 3,
    name: "New York",
    type: "city",
    country: "USA",
    region: "NY",
    lon: -74,
    lat: 40.75,
    description: "A very interesting place",
    recommendations: 1,
  },
  {
    ID: 4,
    name: "London",
    type: "city",
    country: "UK",
    region: "London",
    lon: -0.1,
    lat: 51.51,
    description: "A very interesting place",
    recommendations: 0,
  },
];

sitiosInteres.forEach((location) => {
  var marker = L.marker([location.lat, location.lon]);
  marker.addTo(myMap);
  console.log(location.lat, location.lon, location);
  marker
    .bindPopup(
      `<h4><div>Nombre <span class="name item-val">${location.name} </span></div>
         <h4>Pais <span class="country item-val"> ${location.country}</span></h4>
         <h4>Region <span class="region item-val"> ${location.region}</span></h4>
         <h4>Tipo <span class="type item-val">${location.type} </span></h4>
         <h4>Latitude <span class="latitude item-val"> ${location.lat}</span></h4>
         <h4>Longitude <span class="longitude item-val"> ${location.lon}</span></h4>
         <h4>Recomendaciones <span class="recommendations item-val">${location.recommendations} </span></h4></div>`
    )
    .openPopup();
});


myMap.setView([sitiosInteres[0].lat, sitiosInteres[0].lon], 12);