*----------------------------------------------------------------------*
* Testes do BO via EML, com as tabelas persistentes dubladas
* (cl_osql_test_environment). Nada toca nas tabelas reais.
* O evento é disparado no save, mas sem event binding ativo não há
* consumidor: o teste cobre o estado do BO, não a entrega no broker.
* Que a save_modified monta o evento certo só dá para ver em sistema
* (debugger ou Event Monitor), não aqui.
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
      IMPORTING iv_uuid      TYPE sysuuid_x16
                iv_msgid     TYPE zdt_retorno_jlc-MensagemId
                iv_sucesso   TYPE abap_boolean
                iv_tentativa TYPE zdt_retorno_jlc-Tentativa DEFAULT 1.

    METHODS executar_reenvio
      IMPORTING iv_uuid TYPE sysuuid_x16.

    METHODS gravar.

    METHODS ler_envio
      IMPORTING iv_uuid         TYPE sysuuid_x16
      RETURNING VALUE(rs_envio) TYPE ztenvio_jlc.

    METHODS contar_retornos
      IMPORTING iv_uuid        TYPE sysuuid_x16
      RETURNING VALUE(rv_qtde) TYPE i.

    METHODS criar_inicializa_pendente  FOR TESTING.
    METHODS retorno_sucesso_vira_ok    FOR TESTING.
    METHODS retorno_repetido_banco     FOR TESTING.
    METHODS retorno_repetido_buffer    FOR TESTING.
    METHODS reenviar_so_com_falha      FOR TESTING.
    METHODS reenviar_apos_falha        FOR TESTING.
    METHODS reenviar_respeita_teto     FOR TESTING.
    METHODS retorno_sem_msgid_falha    FOR TESTING.
    METHODS retorno_atrasado_ignora    FOR TESTING.
    METHODS dois_retornos_mesmo_envio  FOR TESTING.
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

  METHOD gravar.
    " Todo commit dos testes passa por aqui: falha no save não pode passar calada.
    COMMIT ENTITIES RESPONSE OF zi_envio_jlc
      FAILED DATA(ls_failed).

    cl_abap_unit_assert=>assert_initial( act = ls_failed-envio ).
    cl_abap_unit_assert=>assert_initial( act = ls_failed-retorno ).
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

    gravar( ).
    rv_uuid = ls_mapped-envio[ 1 ]-EnvioUuid.
  ENDMETHOD.

  METHOD executar_retorno.
    MODIFY ENTITIES OF zi_envio_jlc
      ENTITY Envio
        EXECUTE registrarRetorno
        FROM VALUE #( ( EnvioUuid = iv_uuid
                        %param    = VALUE #( MensagemId = iv_msgid
                                             Tentativa  = iv_tentativa
                                             Sucesso    = iv_sucesso
                                             Mensagem   = 'Retorno de teste' ) ) )
      FAILED DATA(ls_failed).

    cl_abap_unit_assert=>assert_initial( act = ls_failed-envio ).
    cl_abap_unit_assert=>assert_initial( act = ls_failed-retorno ).
  ENDMETHOD.

  METHOD executar_reenvio.
    MODIFY ENTITIES OF zi_envio_jlc
      ENTITY Envio
        EXECUTE reenviar
        FROM VALUE #( ( EnvioUuid = iv_uuid ) )
      FAILED DATA(ls_failed).

    cl_abap_unit_assert=>assert_initial( act = ls_failed-envio ).
  ENDMETHOD.

  METHOD ler_envio.
    SELECT SINGLE FROM ztenvio_jlc
      FIELDS *
      WHERE envio_uuid = @iv_uuid
      INTO @rs_envio.
  ENDMETHOD.

  METHOD contar_retornos.
    SELECT COUNT( * ) FROM ztretorno_jlc
      WHERE envio_uuid = @iv_uuid
      INTO @rv_qtde.
  ENDMETHOD.

  METHOD criar_inicializa_pendente.
    DATA(ls_envio) = ler_envio( criar_envio( ) ).

    cl_abap_unit_assert=>assert_equals( act = ls_envio-status_integ exp = 'P' ).
    cl_abap_unit_assert=>assert_not_initial( act = ls_envio-correlation_id ).
    cl_abap_unit_assert=>assert_equals( act = ls_envio-tentativas exp = 1 ).
  ENDMETHOD.

  METHOD retorno_sucesso_vira_ok.
    DATA(lv_uuid) = criar_envio( ).

    executar_retorno( iv_uuid = lv_uuid iv_msgid = 'MSG-0001' iv_sucesso = abap_true ).
    gravar( ).

    cl_abap_unit_assert=>assert_equals( act = ler_envio( lv_uuid )-status_integ exp = 'O' ).
    cl_abap_unit_assert=>assert_equals( act = contar_retornos( lv_uuid ) exp = 1 ).
  ENDMETHOD.

  METHOD retorno_repetido_banco.
    " Mesma MensagemId em duas LUWs: a segunda acha o retorno no banco.
    DATA(lv_uuid) = criar_envio( ).

    executar_retorno( iv_uuid = lv_uuid iv_msgid = 'MSG-0002' iv_sucesso = abap_true ).
    gravar( ).

    executar_retorno( iv_uuid = lv_uuid iv_msgid = 'MSG-0002' iv_sucesso = abap_false ).
    gravar( ).

    cl_abap_unit_assert=>assert_equals( act = contar_retornos( lv_uuid ) exp = 1 ).

    " O segundo chamado veio com Sucesso = false e foi ignorado: status segue O.
    cl_abap_unit_assert=>assert_equals( act = ler_envio( lv_uuid )-status_integ exp = 'O' ).
  ENDMETHOD.

  METHOD retorno_repetido_buffer.
    " Mesma MensagemId duas vezes antes do commit: a segunda acha o filho no buffer.
    DATA(lv_uuid) = criar_envio( ).

    executar_retorno( iv_uuid = lv_uuid iv_msgid = 'MSG-0003' iv_sucesso = abap_true ).
    executar_retorno( iv_uuid = lv_uuid iv_msgid = 'MSG-0003' iv_sucesso = abap_true ).
    gravar( ).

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
    gravar( ).

    GET PERMISSIONS ONLY INSTANCE FEATURES OF zi_envio_jlc
      ENTITY Envio
        FROM VALUE #( ( EnvioUuid = lv_uuid ) )
        REQUEST VALUE #( %action-reenviar = if_abap_behv=>mk-on )
      RESULT DATA(ls_perm_falha).

    cl_abap_unit_assert=>assert_equals(
      act = ls_perm_falha-instances[ 1 ]-%action-reenviar
      exp = if_abap_behv=>fc-o-enabled ).
  ENDMETHOD.

  METHOD reenviar_apos_falha.
    DATA(lv_uuid) = criar_envio( ).

    executar_retorno( iv_uuid = lv_uuid iv_msgid = 'MSG-0005' iv_sucesso = abap_false ).
    gravar( ).

    executar_reenvio( lv_uuid ).
    gravar( ).

    DATA(ls_envio) = ler_envio( lv_uuid ).
    cl_abap_unit_assert=>assert_equals( act = ls_envio-tentativas exp = 2 ).
    cl_abap_unit_assert=>assert_equals( act = ls_envio-status_integ exp = 'P' ).
  ENDMETHOD.

  METHOD reenviar_respeita_teto.
    DATA(lv_uuid) = criar_envio( ).

    " Falha e reenvio até a tentativa 10 (o teto).
    DO 9 TIMES.
      executar_retorno( iv_uuid      = lv_uuid
                        iv_msgid     = |MSG-T{ sy-index }|
                        iv_sucesso   = abap_false
                        iv_tentativa = CONV #( sy-index ) ).
      gravar( ).
      executar_reenvio( lv_uuid ).
      gravar( ).
    ENDDO.

    cl_abap_unit_assert=>assert_equals( act = ler_envio( lv_uuid )-tentativas exp = 10 ).

    executar_retorno( iv_uuid = lv_uuid iv_msgid = 'MSG-T10' iv_sucesso = abap_false iv_tentativa = 10 ).
    gravar( ).

    " A 11ª tentativa é recusada com erro, e a instância não volta no result.
    MODIFY ENTITIES OF zi_envio_jlc
      ENTITY Envio
        EXECUTE reenviar
        FROM VALUE #( ( EnvioUuid = lv_uuid ) )
      RESULT DATA(lt_result)
      FAILED DATA(ls_failed).

    cl_abap_unit_assert=>assert_not_initial( act = ls_failed-envio ).
    cl_abap_unit_assert=>assert_initial( act = lt_result ).
  ENDMETHOD.

  METHOD retorno_sem_msgid_falha.
    DATA(lv_uuid) = criar_envio( ).

    MODIFY ENTITIES OF zi_envio_jlc
      ENTITY Envio
        EXECUTE registrarRetorno
        FROM VALUE #( ( EnvioUuid = lv_uuid
                        %param    = VALUE #( Tentativa = 1
                                             Sucesso   = abap_true
                                             Mensagem  = 'Sem id' ) ) )
      RESULT DATA(lt_result)
      FAILED DATA(ls_failed).

    cl_abap_unit_assert=>assert_not_initial( act = ls_failed-envio ).
    " Instância em failed não pode aparecer também no result.
    cl_abap_unit_assert=>assert_initial( act = lt_result ).

    gravar( ).
    cl_abap_unit_assert=>assert_equals( act = contar_retornos( lv_uuid ) exp = 0 ).
    cl_abap_unit_assert=>assert_equals( act = ler_envio( lv_uuid )-status_integ exp = 'P' ).
  ENDMETHOD.

  METHOD retorno_atrasado_ignora.
    " Tentativa 1 falha, reenvio abre a tentativa 2. Um sucesso atrasado da
    " tentativa 1 vira histórico, mas não decide o status da tentativa 2.
    DATA(lv_uuid) = criar_envio( ).

    executar_retorno( iv_uuid = lv_uuid iv_msgid = 'MSG-0006' iv_sucesso = abap_false ).
    gravar( ).
    executar_reenvio( lv_uuid ).
    gravar( ).

    executar_retorno( iv_uuid      = lv_uuid
                      iv_msgid     = 'MSG-0007'
                      iv_sucesso   = abap_true
                      iv_tentativa = 1 ).
    gravar( ).

    cl_abap_unit_assert=>assert_equals( act = ler_envio( lv_uuid )-status_integ exp = 'P' ).
    cl_abap_unit_assert=>assert_equals( act = contar_retornos( lv_uuid ) exp = 2 ).
  ENDMETHOD.

  METHOD dois_retornos_mesmo_envio.
    " Mesmo envio duas vezes no keys, MensagemIds diferentes: um update só,
    " dois filhos, e sucesso vence falha na mesma tentativa.
    DATA(lv_uuid) = criar_envio( ).

    MODIFY ENTITIES OF zi_envio_jlc
      ENTITY Envio
        EXECUTE registrarRetorno
        FROM VALUE #( ( EnvioUuid = lv_uuid
                        %param    = VALUE #( MensagemId = 'MSG-0008'
                                             Tentativa  = 1
                                             Sucesso    = abap_false
                                             Mensagem   = 'Falhou' ) )
                      ( EnvioUuid = lv_uuid
                        %param    = VALUE #( MensagemId = 'MSG-0009'
                                             Tentativa  = 1
                                             Sucesso    = abap_true
                                             Mensagem   = 'Processado' ) ) )
      RESULT DATA(lt_result)
      FAILED DATA(ls_failed).

    cl_abap_unit_assert=>assert_initial( act = ls_failed-envio ).
    cl_abap_unit_assert=>assert_initial( act = ls_failed-retorno ).
    cl_abap_unit_assert=>assert_not_initial( act = lt_result ).
    gravar( ).

    DATA(ls_envio) = ler_envio( lv_uuid ).
    cl_abap_unit_assert=>assert_equals( act = ls_envio-status_integ exp = 'O' ).
    cl_abap_unit_assert=>assert_equals( act = ls_envio-mensagem_retorno exp = 'Processado' ).
    cl_abap_unit_assert=>assert_equals( act = contar_retornos( lv_uuid ) exp = 2 ).
  ENDMETHOD.

ENDCLASS.
