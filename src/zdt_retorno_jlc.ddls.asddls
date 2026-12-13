@EndUserText.label: 'Parametro - retorno do consumidor'
define abstract entity ZDT_RETORNO_JLC
{
  MensagemId : abap.char(36);
  Sucesso    : abap_boolean;
  Mensagem   : abap.char(255);
}
