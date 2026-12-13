@AccessControl.authorizationCheck: #NOT_REQUIRED
@EndUserText.label: 'Value help - status da integracao'
@ObjectModel.resultSet.sizeCategory: #XS
define view entity ZI_STATUSINTVH_JLC
  as select from DDCDS_CUSTOMER_DOMAIN_VALUE_T( p_domain_name: 'ZD_STATUS_INTEG_JLC' )
{
      @ObjectModel.text.element: [ 'Texto' ]
  key cast( value_low as ze_status_integ_jlc ) as StatusInteg,
      @Semantics.text: true
      text                                      as Texto
}
where
  language = $session.system_language
