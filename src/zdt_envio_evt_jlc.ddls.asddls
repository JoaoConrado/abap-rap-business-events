@EndUserText.label: 'Payload do evento EnvioSolicitado'
define abstract entity ZDT_ENVIO_EVT_JLC
{
  CorrelationId : sysuuid_c36;
  NotaNum       : abap.char(10);
  Destino       : abap.char(40);
  Tentativa     : abap.int1;
}
