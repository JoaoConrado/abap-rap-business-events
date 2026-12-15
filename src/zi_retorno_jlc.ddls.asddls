@AccessControl.authorizationCheck: #CHECK
@EndUserText.label: 'Retorno do consumidor - interface'
@Metadata.allowExtensions: true
define view entity ZI_RETORNO_JLC
  as select from ztretorno_jlc
  association to parent ZI_ENVIO_JLC as _Envio on $projection.EnvioUuid = _Envio.EnvioUuid
{
  key retorno_uuid          as RetornoUuid,
      envio_uuid            as EnvioUuid,
      mensagem_id           as MensagemId,
      sucesso               as Sucesso,
      mensagem              as Mensagem,
      tentativa             as Tentativa,
      @Semantics.systemDateTime.createdAt: true
      recebido_em           as RecebidoEm,
      @Semantics.systemDateTime.localInstanceLastChangedAt: true
      local_last_changed_at as LocalLastChangedAt,

      _Envio
}
