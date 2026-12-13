@AccessControl.authorizationCheck: #NOT_REQUIRED
@EndUserText.label: 'Envio de integracao - projecao'
@Metadata.allowExtensions: true
@Search.searchable: true
@ObjectModel.semanticKey: [ 'NotaNum' ]
define root view entity ZC_ENVIO_JLC
  provider contract transactional_query
  as projection on ZI_ENVIO_JLC
{
  key EnvioUuid,
      @Search.defaultSearchElement: true
      CorrelationId,
      @Search.defaultSearchElement: true
      NotaNum,
      @Search.defaultSearchElement: true
      Destino,
      Resumo,
      @ObjectModel.text.element: [ 'StatusTexto' ]
      @Consumption.valueHelpDefinition: [{ entity: { name: 'ZI_STATUSINTVH_JLC', element: 'StatusInteg' } }]
      StatusInteg,
      _Status.Texto as StatusTexto,
      MensagemRetorno,
      Tentativas,
      CreatedBy,
      CreatedAt,
      LocalLastChangedBy,
      LocalLastChangedAt,
      LastChangedAt,

      _Retorno : redirected to composition child ZC_RETORNO_JLC,
      _Status
}
