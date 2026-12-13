@AccessControl.authorizationCheck: #NOT_REQUIRED
@EndUserText.label: 'Envio de integracao - interface'
@Metadata.allowExtensions: true
define root view entity ZI_ENVIO_JLC
  as select from ztenvio_jlc
  composition [0..*] of ZI_RETORNO_JLC     as _Retorno
  association [0..1] to ZI_STATUSINTVH_JLC as _Status on $projection.StatusInteg = _Status.StatusInteg
{
  key envio_uuid            as EnvioUuid,
      correlation_id        as CorrelationId,
      nota_num              as NotaNum,
      destino               as Destino,
      resumo                as Resumo,
      status_integ          as StatusInteg,
      mensagem_retorno      as MensagemRetorno,
      tentativas            as Tentativas,
      @Semantics.user.createdBy: true
      created_by            as CreatedBy,
      @Semantics.systemDateTime.createdAt: true
      created_at            as CreatedAt,
      @Semantics.user.localInstanceLastChangedBy: true
      local_last_changed_by as LocalLastChangedBy,
      @Semantics.systemDateTime.localInstanceLastChangedAt: true
      local_last_changed_at as LocalLastChangedAt,
      @Semantics.systemDateTime.lastChangedAt: true
      last_changed_at       as LastChangedAt,

      _Retorno,
      _Status
}
