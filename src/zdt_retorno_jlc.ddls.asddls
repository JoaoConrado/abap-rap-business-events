@EndUserText.label: 'Parametro - retorno do consumidor'
define abstract entity ZDT_RETORNO_JLC
{
  MensagemId : abap.char(36);
  // Tentativa do envio a que este retorno responde (a mesma do evento).
  Tentativa  : abap.int1;
  Sucesso    : abap_boolean;
  Mensagem   : abap.char(255);
}
