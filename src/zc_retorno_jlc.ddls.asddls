@AccessControl.authorizationCheck: #CHECK
@EndUserText.label: 'Retorno do consumidor - projecao'
@Metadata.allowExtensions: true
define view entity ZC_RETORNO_JLC
  as projection on ZI_RETORNO_JLC
{
  key RetornoUuid,
      EnvioUuid,
      MensagemId,
      Sucesso,
      Mensagem,
      Tentativa,
      RecebidoEm,
      LocalLastChangedAt,

      _Envio : redirected to parent ZC_ENVIO_JLC
}
