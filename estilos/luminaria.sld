<?xml version="1.0" encoding="UTF-8"?>
<StyledLayerDescriptor version="1.0.0"
  xsi:schemaLocation="http://www.opengis.net/sld http://schemas.opengis.net/sld/1.0.0/StyledLayerDescriptor.xsd"
  xmlns="http://www.opengis.net/sld" xmlns:ogc="http://www.opengis.net/ogc"
  xmlns:xlink="http://www.w3.org/1999/xlink" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <NamedLayer>
    <Name>luminaria</Name>
    <UserStyle>
      <Title>Luminarias por tipo de fuente</Title>
      <FeatureTypeStyle>
        <Rule>
          <Title>LED</Title>
          <ogc:Filter><ogc:PropertyIsEqualTo><ogc:PropertyName>tipo_fuente</ogc:PropertyName><ogc:Literal>LED</ogc:Literal></ogc:PropertyIsEqualTo></ogc:Filter>
          <MaxScaleDenominator>8000</MaxScaleDenominator>
          <PointSymbolizer><Graphic><Mark><WellKnownName>circle</WellKnownName>
              <Fill><CssParameter name="fill">#0EA5E9</CssParameter></Fill>
              <Stroke><CssParameter name="stroke">#FFFFFF</CssParameter><CssParameter name="stroke-width">0.5</CssParameter></Stroke>
            </Mark><Size>5</Size></Graphic></PointSymbolizer>
        </Rule>
        <Rule>
          <Title>Sodio</Title>
          <ogc:Filter><ogc:PropertyIsEqualTo><ogc:PropertyName>tipo_fuente</ogc:PropertyName><ogc:Literal>SODIO</ogc:Literal></ogc:PropertyIsEqualTo></ogc:Filter>
          <MaxScaleDenominator>8000</MaxScaleDenominator>
          <PointSymbolizer><Graphic><Mark><WellKnownName>circle</WellKnownName>
              <Fill><CssParameter name="fill">#F59E0B</CssParameter></Fill>
              <Stroke><CssParameter name="stroke">#FFFFFF</CssParameter><CssParameter name="stroke-width">0.5</CssParameter></Stroke>
            </Mark><Size>5</Size></Graphic></PointSymbolizer>
        </Rule>
        <Rule>
          <Title>Otra</Title>
          <ogc:Filter><ogc:And><ogc:PropertyIsNotEqualTo><ogc:PropertyName>tipo_fuente</ogc:PropertyName><ogc:Literal>LED</ogc:Literal></ogc:PropertyIsNotEqualTo><ogc:PropertyIsNotEqualTo><ogc:PropertyName>tipo_fuente</ogc:PropertyName><ogc:Literal>SODIO</ogc:Literal></ogc:PropertyIsNotEqualTo></ogc:And></ogc:Filter>
          <MaxScaleDenominator>8000</MaxScaleDenominator>
          <PointSymbolizer><Graphic><Mark><WellKnownName>circle</WellKnownName>
              <Fill><CssParameter name="fill">#A3A3A3</CssParameter></Fill>
              <Stroke><CssParameter name="stroke">#FFFFFF</CssParameter><CssParameter name="stroke-width">0.5</CssParameter></Stroke>
            </Mark><Size>5</Size></Graphic></PointSymbolizer>
        </Rule>
      </FeatureTypeStyle>
    </UserStyle>
  </NamedLayer>
</StyledLayerDescriptor>
