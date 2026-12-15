# Event-driven

[![abaplint](https://github.com/JoaoConrado/abap-rap-business-events/actions/workflows/abaplint.yml/badge.svg)](https://github.com/JoaoConrado/abap-rap-business-events/actions/workflows/abaplint.yml)

Registro de envios de integração que publica um business event a cada envio e recebe o
resultado do consumidor por um callback. Quarto projeto da trilha.

## Fluxo

    1. cria o envio          -> determination: CorrelationId, status P, tentativa 1
    2. commit                -> a lsc_ dispara EnvioSolicitado
    3. o broker entrega ao consumidor (um iFlow, por exemplo)
    4. o consumidor chama registrarRetorno pela Web API
                             -> grava o retorno e muda o status para O ou F
    5. se falhou, reenviar   -> tentativa + 1, status P, evento de novo

Ninguém orquestra nada. O BO avisa o que aconteceu, e o consumidor decide o que fazer e responde
pela API do BO.

## Decisões

O BO é `managed with additional save`: o framework grava as tabelas e a `save_modified` existe só
para disparar o evento. O evento tem que sair no save e não no handler, porque só pode existir
se a transação gravar. Ele só é entregue ao broker depois do commit; se der rollback, morre
junto.

O payload é enxuto: CorrelationId, número da nota, destino e tentativa. Evento é aviso, não
cópia do registro. Quem precisar de mais lê pela API.

A entrega é "pelo menos uma vez", então o callback tem que ser idempotente. Cada retorno vira um
filho (`ZI_RETORNO_JLC`) com o `MensagemId` que o consumidor manda. Se o mesmo `MensagemId`
chegar de novo, a action devolve o envio como está, com uma mensagem informativa e sem erro.
Erro faria o consumidor tentar de novo para sempre. O filho grava na mesma LUW do status, então
ou ficam os dois ou nenhum. Por isso descartei a ideia de uma tabela avulsa de mensagens
processadas gravada no handler.

O filho só é criado pela action (`internal create`) e não tem update nem delete, porque histórico
de retorno não se altera.

São dois bindings: OData V4 UI para acompanhar os envios e OData V4 Web API para o consumidor,
com usuário técnico via communication arrangement.

## Como subir

Pacote `ZRAP04_EVENT_JLC` debaixo de `ZLOCAL`, pull pelo abapGit e o
[adt/MANUAL.md](adt/MANUAL.md) para os dois bindings, o event binding e o communication scenario.
O MANUAL também traz um exemplo de chamada HTTP do callback, com CSRF token e If-Match.

## Testes

5 testes ABAP Unit via EML com as tabelas dubladas: inicialização, retorno com sucesso, mesmo
`MensagemId` em duas LUWs, mesmo `MensagemId` no mesmo buffer e `reenviar` habilitado só em
falha. A entrega ao broker não dá para cobrir em teste unitário.

## Com Event Mesh e iFlow

Sem broker na trial (ainda vou confirmar), o evento é disparado e descartado, e o callback é
testado à mão. Com Event Mesh entram o arrangement `SAP_COM_0092` e o topic
`zjlc.trilha.Envio.Solicitado.v1`, sem mudar uma linha de ABAP. O iFlow assina a fila pelo
adapter AMQP, processa e chama a action de volta. O `MensagemId` precisa ser estável por
resultado, senão a idempotência não protege contra o retry do próprio iFlow.

## Situação

Escrito antes de ativar na trial. Os pontos mais incertos são a sintaxe do `RAISE ENTITY EVENT`
em strict 2 e o `internal create` na associação; está tudo no fim do MANUAL. As views não têm
DCL, para manter o foco no tema.
