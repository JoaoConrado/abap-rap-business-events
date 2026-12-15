*----------------------------------------------------------------------*
* Handlers do BO ZI_ENVIO_JLC (managed with additional save, sem draft)
* Fase de interação: tudo aqui trabalha no buffer transacional via EML.
* Nada de COMMIT WORK nem UPDATE direto na tabela: quem grava é o framework.
* O evento EnvioSolicitado é disparado só na lsc_ (fase de save).
*----------------------------------------------------------------------*
CLASS lhc_envio DEFINITION INHERITING FROM cl_abap_behavior_handler.
  PRIVATE SECTION.
    CONSTANTS:
      BEGIN OF gc_status,
        pendente    TYPE ze_status_integ_jlc VALUE 'P',
        " E fica reservado para um ack intermediário do consumidor
        " (recebido, ainda processando). Não usado nesta versão.
        enviado     TYPE ze_status_integ_jlc VALUE 'E',
        processado  TYPE ze_status_integ_jlc VALUE 'O',
        falha       TYPE ze_status_integ_jlc VALUE 'F',
      END OF gc_status.

    TYPES tt_rng_msgid TYPE RANGE OF ztretorno_jlc-mensagem_id.

    METHODS get_global_authorizations FOR GLOBAL AUTHORIZATION
      IMPORTING REQUEST requested_authorizations FOR Envio RESULT result.

    METHODS get_instance_features FOR INSTANCE FEATURES
      IMPORTING keys REQUEST requested_features FOR Envio RESULT result.

    METHODS inicializar FOR DETERMINE ON MODIFY
      IMPORTING keys FOR Envio~inicializar.

    METHODS validardestino FOR VALIDATE ON SAVE
      IMPORTING keys FOR Envio~validarDestino.

    METHODS reenviar FOR MODIFY
      IMPORTING keys FOR ACTION Envio~reenviar RESULT result.

    METHODS registrarretorno FOR MODIFY
      IMPORTING keys FOR ACTION Envio~registrarRetorno RESULT result.
ENDCLASS.

CLASS lhc_envio IMPLEMENTATION.

  METHOD get_global_authorizations.
    " Autorização que não depende do registro. Na Web API quem chama é o
    " usuário técnico do communication arrangement; o controle de acesso
    " de verdade fica no communication scenario (ver adt/MANUAL.md).
    IF requested_authorizations-%create = if_abap_behv=>mk-on.
      result-%create = if_abap_behv=>auth-allowed.
    ENDIF.
    IF requested_authorizations-%update = if_abap_behv=>mk-on.
      result-%update = if_abap_behv=>auth-allowed.
    ENDIF.
    IF requested_authorizations-%delete = if_abap_behv=>mk-on.
      result-%delete = if_abap_behv=>auth-allowed.
    ENDIF.
    IF requested_authorizations-%action-reenviar = if_abap_behv=>mk-on.
      result-%action-reenviar = if_abap_behv=>auth-allowed.
    ENDIF.
    IF requested_authorizations-%action-registrarRetorno = if_abap_behv=>mk-on.
      result-%action-registrarRetorno = if_abap_behv=>auth-allowed.
    ENDIF.
  ENDMETHOD.

  METHOD get_instance_features.
    READ ENTITIES OF zi_envio_jlc IN LOCAL MODE
      ENTITY Envio
        FIELDS ( StatusInteg ) WITH CORRESPONDING #( keys )
      RESULT DATA(lt_envios)
      FAILED failed.

    " registrarRetorno fica SEMPRE habilitada, de propósito: se desabilitasse
    " depois do status O, a reentrega (at least once) de um retorno já
    " processado viraria erro em vez de "já processado". A decisão de não
    " fazer nada é da própria action (idempotência), não do feature control.
    result = VALUE #(
      FOR ls_envio IN lt_envios
      ( %tky                     = ls_envio-%tky
        %action-reenviar         = COND #( WHEN ls_envio-StatusInteg = gc_status-falha
                                           THEN if_abap_behv=>fc-o-enabled
                                           ELSE if_abap_behv=>fc-o-disabled )
        %action-registrarRetorno = if_abap_behv=>fc-o-enabled ) ).
  ENDMETHOD.

  METHOD inicializar.
    READ ENTITIES OF zi_envio_jlc IN LOCAL MODE
      ENTITY Envio
        FIELDS ( CorrelationId ) WITH CORRESPONDING #( keys )
      RESULT DATA(lt_envios).

    " Só mexe em quem ainda não foi inicializado (idempotente se rodar de novo).
    DELETE lt_envios WHERE CorrelationId IS NOT INITIAL.
    IF lt_envios IS INITIAL.
      RETURN.
    ENDIF.

    DATA lt_update TYPE TABLE FOR UPDATE zi_envio_jlc\\Envio.

    LOOP AT lt_envios INTO DATA(ls_envio).
      TRY.
          " CorrelationId acompanha o envio em todas as tentativas e volta
          " no evento: é o que o consumidor usa para casar ida e volta.
          DATA(lv_correlation) = cl_system_uuid=>create_uuid_c36_static( ).
        CATCH cx_uuid_error.
          APPEND VALUE #( %tky = ls_envio-%tky
                          %msg = new_message_with_text(
                                   severity = if_abap_behv_message=>severity-error
                                   text     = 'Falha ao gerar o CorrelationId' ) ) TO reported-envio.
          CONTINUE.
      ENDTRY.

      APPEND VALUE #( %tky          = ls_envio-%tky
                      CorrelationId = lv_correlation
                      StatusInteg   = gc_status-pendente
                      Tentativas    = 1 ) TO lt_update.
    ENDLOOP.

    IF lt_update IS INITIAL.
      RETURN.
    ENDIF.

    MODIFY ENTITIES OF zi_envio_jlc IN LOCAL MODE
      ENTITY Envio
        UPDATE FIELDS ( CorrelationId StatusInteg Tentativas ) WITH lt_update
      REPORTED DATA(ls_reported).

    reported = CORRESPONDING #( DEEP ls_reported ).
  ENDMETHOD.

  METHOD validardestino.
    READ ENTITIES OF zi_envio_jlc IN LOCAL MODE
      ENTITY Envio
        FIELDS ( Destino ) WITH CORRESPONDING #( keys )
      RESULT DATA(lt_envios).

    LOOP AT lt_envios INTO DATA(ls_envio).
      " Destino é um nome lógico (ex.: SISTEMA_FISCAL), não uma URL.
      " Quem resolve o endereço real é o consumidor (iFlow).
      IF ls_envio-Destino IS INITIAL
         OR NOT matches( val = condense( ls_envio-Destino ) regex = `^[A-Za-z0-9_\-\.]+$` ).
        APPEND VALUE #( %tky = ls_envio-%tky ) TO failed-envio.
        APPEND VALUE #( %tky             = ls_envio-%tky
                        %msg             = new_message_with_text(
                                             severity = if_abap_behv_message=>severity-error
                                             text     = 'Destino deve ser um nome lógico sem espaços' )
                        %element-Destino = if_abap_behv=>mk-on ) TO reported-envio.
      ENDIF.
    ENDLOOP.
  ENDMETHOD.

  METHOD reenviar.
    READ ENTITIES OF zi_envio_jlc IN LOCAL MODE
      ENTITY Envio
        FIELDS ( StatusInteg Tentativas ) WITH CORRESPONDING #( keys )
      RESULT DATA(lt_envios)
      FAILED failed.

    DATA lt_update TYPE TABLE FOR UPDATE zi_envio_jlc\\Envio.

    LOOP AT lt_envios INTO DATA(ls_envio).
      " Defesa em profundidade: o feature control já bloqueia na UI/API,
      " mas EML IN LOCAL MODE (ou outro BO) passaria por cima dele.
      IF ls_envio-StatusInteg <> gc_status-falha.
        APPEND VALUE #( %tky = ls_envio-%tky ) TO failed-envio.
        APPEND VALUE #( %tky = ls_envio-%tky
                        %msg = new_message_with_text(
                                 severity = if_abap_behv_message=>severity-error
                                 text     = 'Só é possível reenviar envio com falha' ) ) TO reported-envio.
        CONTINUE.
      ENDIF.

      " Mudar Tentativas é o sinal que a lsc_ usa para disparar o evento de novo.
      APPEND VALUE #( %tky        = ls_envio-%tky
                      StatusInteg = gc_status-pendente
                      Tentativas  = ls_envio-Tentativas + 1 ) TO lt_update.
    ENDLOOP.

    IF lt_update IS NOT INITIAL.
      MODIFY ENTITIES OF zi_envio_jlc IN LOCAL MODE
        ENTITY Envio
          UPDATE FIELDS ( StatusInteg Tentativas ) WITH lt_update
        FAILED DATA(ls_failed_mod)
        REPORTED DATA(ls_reported_mod).

      APPEND LINES OF ls_failed_mod-envio   TO failed-envio.
      APPEND LINES OF ls_reported_mod-envio TO reported-envio.
    ENDIF.

    READ ENTITIES OF zi_envio_jlc IN LOCAL MODE
      ENTITY Envio
        ALL FIELDS WITH CORRESPONDING #( keys )
      RESULT DATA(lt_result).

    result = VALUE #( FOR ls_res IN lt_result
                      ( %tky   = ls_res-%tky
                        %param = ls_res ) ).
  ENDMETHOD.

  METHOD registrarretorno.
    " Callback do consumidor. Idempotente por MensagemId: o broker entrega
    " "at least once" e o consumidor pode repetir a chamada (timeout, retry
    " do iFlow). Repetir a mesma mensagem não pode mudar nada.
    READ ENTITIES OF zi_envio_jlc IN LOCAL MODE
      ENTITY Envio
        FIELDS ( StatusInteg ) WITH CORRESPONDING #( keys )
      RESULT DATA(lt_envios)
      FAILED failed.

    " 1) Buffer: retornos desta instância criados nesta mesma LUW (ainda não
    "    gravados) e os já persistidos. Em managed o READ BY associação junta
    "    banco + buffer, mas só enxerga os filhos DESTE envio.
    READ ENTITIES OF zi_envio_jlc IN LOCAL MODE
      ENTITY Envio BY \_Retorno
        FIELDS ( MensagemId ) WITH CORRESPONDING #( keys )
      RESULT DATA(lt_ret_buffer).

    " 2) Banco: MensagemId é único por mensagem do consumidor, não por envio.
    "    O SELECT pega reentrega apontando para outro envio por engano.
    DATA lt_rng_msgid TYPE tt_rng_msgid.
    LOOP AT keys INTO DATA(ls_key_rng) WHERE %param-MensagemId IS NOT INITIAL.
      APPEND VALUE #( sign = 'I' option = 'EQ' low = ls_key_rng-%param-MensagemId ) TO lt_rng_msgid.
    ENDLOOP.

    IF lt_rng_msgid IS NOT INITIAL.
      SELECT FROM ztretorno_jlc
        FIELDS mensagem_id
        WHERE mensagem_id IN @lt_rng_msgid
        ORDER BY mensagem_id
        INTO TABLE @DATA(lt_ret_banco).
    ENDIF.

    DATA lt_create TYPE TABLE FOR CREATE zi_envio_jlc\_Retorno.
    DATA lt_update TYPE TABLE FOR UPDATE zi_envio_jlc\\Envio.
    " 3) Lote: a mesma MensagemId repetida dentro da própria requisição.
    DATA lt_vistos TYPE SORTED TABLE OF ztretorno_jlc-mensagem_id WITH UNIQUE KEY table_line.
    DATA lv_cid    TYPE i.

    LOOP AT keys INTO DATA(ls_key).
      IF NOT line_exists( lt_envios[ EnvioUuid = ls_key-EnvioUuid ] ).
        CONTINUE. " instância inexistente: o READ acima já preencheu failed
      ENDIF.

      DATA(lv_msgid) = ls_key-%param-MensagemId.

      IF lv_msgid IS INITIAL.
        APPEND VALUE #( %tky = ls_key-%tky ) TO failed-envio.
        APPEND VALUE #( %tky = ls_key-%tky
                        %msg = new_message_with_text(
                                 severity = if_abap_behv_message=>severity-error
                                 text     = 'MensagemId é obrigatório no retorno' ) ) TO reported-envio.
        CONTINUE.
      ENDIF.

      IF line_exists( lt_ret_banco[ mensagem_id = lv_msgid ] )
         OR line_exists( lt_ret_buffer[ MensagemId = lv_msgid ] )
         OR line_exists( lt_vistos[ table_line = lv_msgid ] ).
        " Já processado: não é erro. Devolve a instância como está e avisa.
        APPEND VALUE #( %tky = ls_key-%tky
                        %msg = new_message_with_text(
                                 severity = if_abap_behv_message=>severity-information
                                 text     = |Retorno { lv_msgid } já processado| ) ) TO reported-envio.
        CONTINUE.
      ENDIF.

      INSERT lv_msgid INTO TABLE lt_vistos.
      lv_cid += 1.

      APPEND VALUE #( %tky    = ls_key-%tky
                      %target = VALUE #( ( %cid       = |RET{ lv_cid }|
                                           MensagemId = lv_msgid
                                           Sucesso    = ls_key-%param-Sucesso
                                           Mensagem   = ls_key-%param-Mensagem ) ) ) TO lt_create.

      APPEND VALUE #( %tky            = ls_key-%tky
                      StatusInteg     = COND #( WHEN ls_key-%param-Sucesso = abap_true
                                                THEN gc_status-processado
                                                ELSE gc_status-falha )
                      MensagemRetorno = ls_key-%param-Mensagem ) TO lt_update.
    ENDLOOP.

    IF lt_create IS NOT INITIAL.
      " Filho e status na mesma LUW: ou grava os dois, ou nenhum.
      MODIFY ENTITIES OF zi_envio_jlc IN LOCAL MODE
        ENTITY Envio
          UPDATE FIELDS ( StatusInteg MensagemRetorno ) WITH lt_update
          CREATE BY \_Retorno FIELDS ( MensagemId Sucesso Mensagem ) WITH lt_create
        FAILED DATA(ls_failed_mod)
        REPORTED DATA(ls_reported_mod).

      APPEND LINES OF ls_failed_mod-envio     TO failed-envio.
      APPEND LINES OF ls_failed_mod-retorno   TO failed-retorno.
      APPEND LINES OF ls_reported_mod-envio   TO reported-envio.
      APPEND LINES OF ls_reported_mod-retorno TO reported-retorno.
    ENDIF.

    READ ENTITIES OF zi_envio_jlc IN LOCAL MODE
      ENTITY Envio
        ALL FIELDS WITH CORRESPONDING #( keys )
      RESULT DATA(lt_result).

    result = VALUE #( FOR ls_res IN lt_result
                      ( %tky   = ls_res-%tky
                        %param = ls_res ) ).
  ENDMETHOD.

ENDCLASS.

*----------------------------------------------------------------------*
* Saver: fase de save. Em "managed with additional save" o framework grava
* as tabelas do BO e chama save_modified para o que for "a mais" — aqui,
* o disparo do business event.
*
* Por que o RAISE fica aqui e não no handler: o evento só pode sair se a
* transação for gravada. RAISE ENTITY EVENT só é permitido na fase de save
* e o framework só entrega o evento ao broker DEPOIS do commit com sucesso;
* se houver rollback, o evento é descartado junto. Entrega "at least once":
* o consumidor pode receber o mesmo evento mais de uma vez e precisa tratar
* (por isso o callback é idempotente e o evento leva Tentativa).
*----------------------------------------------------------------------*
CLASS lsc_zi_envio_jlc DEFINITION INHERITING FROM cl_abap_behavior_saver.
  PROTECTED SECTION.
    METHODS check_before_save REDEFINITION.
    METHODS save_modified     REDEFINITION.
    METHODS cleanup           REDEFINITION.
    METHODS cleanup_finalize  REDEFINITION.
ENDCLASS.

CLASS lsc_zi_envio_jlc IMPLEMENTATION.

  METHOD check_before_save.
    " Validações do BDEF já rodam antes; nada extra aqui.
  ENDMETHOD.

  METHOD save_modified.
    DATA lt_evento TYPE TABLE FOR EVENT zi_envio_jlc~EnvioSolicitado.

    " Criados: create-envio traz o estado final da instância (inclusive o
    " que a determination inicializar preencheu).
    LOOP AT create-envio INTO DATA(ls_criado).
      APPEND VALUE #( %key   = ls_criado-%key
                      %param = VALUE #( CorrelationId = ls_criado-CorrelationId
                                        NotaNum       = ls_criado-NotaNum
                                        Destino       = ls_criado-Destino
                                        Tentativa     = ls_criado-Tentativas ) ) TO lt_evento.
    ENDLOOP.

    " Atualizados: só interessa reenvio, sinalizado por Tentativas alterado.
    " registrarRetorno também gera update (status), mas não mexe em Tentativas.
    DATA lt_reenvio TYPE TABLE FOR READ IMPORT zi_envio_jlc\\Envio.
    LOOP AT update-envio INTO DATA(ls_alterado)
         WHERE %control-Tentativas = if_abap_behv=>mk-on.
      APPEND VALUE #( %key = ls_alterado-%key ) TO lt_reenvio.
    ENDLOOP.

    IF lt_reenvio IS NOT INITIAL.
      " No update só vêm os campos alterados; o resto do payload sai do buffer.
      READ ENTITIES OF zi_envio_jlc IN LOCAL MODE
        ENTITY Envio
          FIELDS ( CorrelationId NotaNum Destino Tentativas ) WITH lt_reenvio
        RESULT DATA(lt_dados).

      LOOP AT lt_dados INTO DATA(ls_dado).
        APPEND VALUE #( %key   = ls_dado-%key
                        %param = VALUE #( CorrelationId = ls_dado-CorrelationId
                                          NotaNum       = ls_dado-NotaNum
                                          Destino       = ls_dado-Destino
                                          Tentativa     = ls_dado-Tentativas ) ) TO lt_evento.
      ENDLOOP.
    ENDIF.

    IF lt_evento IS NOT INITIAL.
      RAISE ENTITY EVENT zi_envio_jlc~EnvioSolicitado FROM lt_evento.
    ENDIF.
  ENDMETHOD.

  METHOD cleanup.
    " Sem buffer próprio a limpar: o estado é todo do framework.
  ENDMETHOD.

  METHOD cleanup_finalize.
    " Idem: nada acumulado fora do framework.
  ENDMETHOD.

ENDCLASS.
