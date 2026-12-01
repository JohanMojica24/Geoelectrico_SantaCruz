<?xml version="1.0" encoding="UTF-8"?>
<StyledLayerDescriptor version="1.0.0"
  xsi:schemaLocation="http://www.opengis.net/sld http://schemas.opengis.net/sld/1.0.0/StyledLayerDescriptor.xsd"
  xmlns="http://www.opengis.net/sld" xmlns:ogc="http://www.opengis.net/ogc"
  xmlns:xlink="http://www.w3.org/1999/xlink" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <NamedLayer>
    <Name>comuna</Name>
    <UserStyle>
      <Title>Comunas (Santa Cruz resaltada)</Title>
      <FeatureTypeStyle>
        <Rule>
          <Title>Santa Cruz</Title>
          <ogc:Filter><ogc:PropertyIsEqualTo><ogc:PropertyName>nombre</ogc:PropertyName><ogc:Literal>SANTA CRUZ</ogc:Literal></ogc:PropertyIsEqualTo></ogc:Filter>
          <PolygonSymbolizer><Stroke><CssParameter name="stroke">#0F172A</CssParameter><CssParameter name="stroke-width">2.5</CssParameter></Stroke></PolygonSymbolizer>
        </Rule>
        <Rule>
          <Title>Otras comunas</Title>
          <ogc:Filter><ogc:PropertyIsNotEqualTo><ogc:PropertyName>nombre</ogc:PropertyName><ogc:Literal>SANTA CRUZ</ogc:Literal></ogc:PropertyIsNotEqualTo></ogc:Filter>
          <PolygonSymbolizer><Stroke><CssParameter name="stroke">#94A3B8</CssParameter><CssParameter name="stroke-width">1</CssParameter><CssParameter name="stroke-dasharray">4 3</CssParameter></Stroke></PolygonSymbolizer>
        </Rule>
      </FeatureTypeStyle>
    </UserStyle>
  </NamedLayer>
</StyledLayerDescriptor>
