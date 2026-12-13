*----------------------------------------------------------------------*
* Testes do BO via EML, com as tabelas persistentes dubladas
* (cl_osql_test_environment). Nada toca nas tabelas reais.
* O evento é disparado no save, mas sem event binding ativo não há
* consumidor: o teste cobre o estado do BO, não a entrega no broker.
*----------------------------------------------------------------------*
CLASS ltc_envio DEFINITION FINAL FOR TESTING
  DURATION SHORT
  RISK LEVEL HARMLESS.

  PRIVATE SECTION.
    CLASS-DATA go_sql_env TYPE REF TO if_osql_test_environment.

    CLASS-METHODS class_setup.
    CLASS-METHODS class_teardown.
    METHODS teardown.

    METHODS criar_envio
      RETURNING VALUE(rv_uuid) TYPE sysuuid_x16.

    METHODS executar_retorno
      IMPORTING iv_uuid    TYPE sysuuid_x16
                iv_msgid   TYPE zdt_retorno_jlc-MensagemId
                iv_sucesso TYPE abap_boolean.

    METHODS contar_retornos
      IMPORTING iv_uuid         TYPE sysuuid_x16
      RETURNING VALUE(rv_qtde)  TYPE i.

    METHODS criar_inicializa_pendente  FOR TESTING.
    METHODS retorno_sucesso_vira_ok    FOR TESTING.
    METHODS retorno_repetido_banco     FOR TESTING.
    METHODS retorno_repetido_buffer    FOR TESTING.
    METHODS reenviar_so_com_falha      FOR TESTING.
ENDCLASS.

CLASS ltc_envio IMPLEMENTATION.

  METHOD class_setup.
    go_sql_env = cl_osql_test_environment=>create(
                   i_dependency_list = VALUE #( ( 'ZTENVIO_JLC' )
                                                ( 'ZTRETORNO_JLC' ) ) ).
  ENDMETHOD.

  METHOD class_teardown.
    go_sql_env->destroy( ).
  ENDMETHOD.

  METHOD teardown.
    ROLLBACK ENTITIES.
    go_sql_env->clear_doubles( ).
  ENDMETHOD.

  METHOD criar_envio.
    MODIFY ENTITIES OF zi_envio_jlc
      ENTITY Envio
        CREATE FIELDS ( NotaNum Destino Resumo )
        WITH VALUE #( ( %cid    = 'E1'
                        NotaNum = '0000012345'
                        Destino = 'SISTEMA_FISCAL'
                        Resumo  = 'Envio de teste' ) )
      MAPPED DATA(ls_mapped).

    COMMIT ENTITIES RESPONSE OF zi_envio_jlc
      FAILED DATA(ls_failed).

    cl_abap_unit_assert=>assert_initial( act = ls_failed-envio ).
    rv_uuid = ls_mapped-envio[ 1 ]-EnvioUuid.
  ENDMETHOD.

  METHOD executar_retorno.
    MODIFY ENTITIES OF zi_envio_jlc
      ENTITY Envio
        EXECUTE registrarRetorno
        FROM VALUE #( ( EnvioUuid = iv_uuid
                        %param    = VALUE #( MensagemId = iv_msgid
                                             Sucesso    = iv_sucesso
                                             Mensagem   = 'Retorno de teste' ) ) )
      FAILED DATA(ls_failed).

    cl_abap_unit_assert=>assert_initial( act = ls_failed-envio ).
  ENDMETHOD.

  METHOD contar_retornos.
    SELECT COUNT( * ) FROM ztretorno_jlc
      WHERE envio_uuid = @iv_uuid
      INTO @rv_qtde.
  ENDMETHOD.

  METHOD criar_inicializa_pendente.
    DATA(lv_uuid) = criar_envio( ).

    SELECT SINGLE FROM ztenvio_jlc
      FIELDS status_integ, correlation_id, tentativas
      WHERE envio_uuid = @lv_uuid
      INTO @DATA(ls_envio).

    cl_abap_unit_assert=>assert_equals( act = ls_envio-status_integ exp = 'P' ).
    cl_abap_unit_assert=>assert_not_initial( act = ls_envio-correlation_id ).
    cl_abap_unit_assert=>assert_equals( act = ls_envio-tentativas exp = 1 ).
  ENDMETHOD.

  METHOD retorno_sucesso_vira_ok.
    DATA(lv_uuid) = criar_envio( ).

    executar_retorno( iv_uuid = lv_uuid iv_msgid = 'MSG-0001' iv_sucesso = abap_true ).
    COMMIT ENTITIES RESPONSE OF zi_envio_jlc
      FAILED DATA(ls_failed).
    cl_abap_unit_assert=>assert_initial( act = ls_failed-envio ).

    SELECT SINGLE FROM ztenvio_jlc
      FIELDS status_integ
      WHERE envio_uuid = @lv_uuid
      INTO @DATA(lv_status).

    cl_abap_unit_assert=>assert_equals( act = lv_status exp = 'O' ).
    cl_abap_unit_assert=>assert_equals( act = contar_retornos( lv_uuid ) exp = 1 ).
  ENDMETHOD.

  METHOD retorno_repetido_banco.
    " Mesma MensagemId em duas LUWs: a segunda acha o retorno no banco.
    DATA(lv_uuid) = criar_envio( ).

    executar_retorno( iv_uuid = lv_uuid iv_msgid = 'MSG-0002' iv_sucesso = abap_true ).
    COMMIT ENTITIES.

    executar_retorno( iv_uuid = lv_uuid iv_msgid = 'MSG-0002' iv_sucesso = abap_false ).
    COMMIT ENTITIES RESPONSE OF zi_envio_jlc
      FAILED DATA(ls_failed).
    cl_abap_unit_assert=>assert_initial( act = ls_failed-envio ).

    cl_abap_unit_assert=>assert_equals( act = contar_retornos( lv_uuid ) exp = 1 ).

    " O segundo chamado veio com Sucesso = false e foi ignorado: status segue O.
    SELECT SINGLE FROM ztenvio_jlc
      FIELDS status_integ
      WHERE envio_uuid = @lv_uuid
      INTO @DATA(lv_status).
    cl_abap_unit_assert=>assert_equals( act = lv_status exp = 'O' ).
  ENDMETHOD.

  METHOD retorno_repetido_buffer.
    " Mesma MensagemId duas vezes antes do commit: a segunda acha o filho no buffer.
    DATA(lv_uuid) = criar_envio( ).

    executar_retorno( iv_uuid = lv_uuid iv_msgid = 'MSG-0003' iv_sucesso = abap_true ).
    executar_retorno( iv_uuid = lv_uuid iv_msgid = 'MSG-0003' iv_sucesso = abap_true ).
    COMMIT ENTITIES RESPONSE OF zi_envio_jlc
      FAILED DATA(ls_failed).
    cl_abap_unit_assert=>assert_initial( act = ls_failed-envio ).

    cl_abap_unit_assert=>assert_equals( act = contar_retornos( lv_uuid ) exp = 1 ).
  ENDMETHOD.

  METHOD reenviar_so_com_falha.
    DATA(lv_uuid) = criar_envio( ).

    " Pendente: reenviar desabilitado.
    GET PERMISSIONS ONLY INSTANCE FEATURES OF zi_envio_jlc
      ENTITY Envio
        FROM VALUE #( ( EnvioUuid = lv_uuid ) )
        REQUEST VALUE #( %action-reenviar = if_abap_behv=>mk-on )
      RESULT DATA(ls_perm_pendente).

    cl_abap_unit_assert=>assert_equals(
      act = ls_perm_pendente-instances[ 1 ]-%action-reenviar
      exp = if_abap_behv=>fc-o-disabled ).

    " Falha: reenviar habilitado.
    executar_retorno( iv_uuid = lv_uuid iv_msgid = 'MSG-0004' iv_sucesso = abap_false ).
    COMMIT ENTITIES.

    GET PERMISSIONS ONLY INSTANCE FEATURES OF zi_envio_jlc
      ENTITY Envio
        FROM VALUE #( ( EnvioUuid = lv_uuid ) )
        REQUEST VALUE #( %action-reenviar = if_abap_behv=>mk-on )
      RESULT DATA(ls_perm_falha).

    cl_abap_unit_assert=>assert_equals(
      act = ls_perm_falha-instances[ 1 ]-%action-reenviar
      exp = if_abap_behv=>fc-o-enabled ).
  ENDMETHOD.

ENDCLASS.
