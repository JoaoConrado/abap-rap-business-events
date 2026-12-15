# Event-driven

[![abaplint](https://github.com/JoaoConrado/abap-rap-business-events/actions/workflows/abaplint.yml/badge.svg)](https://github.com/JoaoConrado/abap-rap-business-events/actions/workflows/abaplint.yml)

Registro de envios de integração que publica um business event a cada envio e recebe o
resultado do consumidor por um callback. Quarto projeto da trilha.

## Fluxo

    1. cria o envio          -> determination: CorrelationId, status P, tentativa 1
    2. commit                -> a lsc_ dispara EnvioSolicitado
    3. o broker entrega ao consumidor (um iFlow, por exemplo)
    4. o consumidor chama registrarRetorno pela Web API, com a tentativa do evento
                             -> grava o retorno e muda o status para O ou F
    5. se falhou, reenviar   -> tentativa + 1, status P, evento de novo (até 10)

Ninguém orquestra nada. O BO avisa o que aconteceu, e o consumidor decide o que fazer e responde
pela API do BO.

## Decisões

O BO é `managed with additional save with full data`: o framework grava as tabelas e a
`save_modified` existe só para disparar o evento, montado direto do que chega no create e no
update, sem ler nada na fase de save. O evento tem que sair no save e não no handler, porque só pode existir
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

O `MensagemId` é único no sistema todo, não por envio, com índice único na tabela como última
barreira (passo manual no MANUAL).

O status só obedece ao retorno da tentativa vigente. Um retorno atrasado de uma tentativa antiga
vira histórico e não mexe no status, senão um "falhou" velho derrubaria um reenvio em andamento.
`O` é final: depois de processado, nada volta para `F`. Se chegarem vários retornos do mesmo
envio na mesma requisição, o sucesso vence e o envio recebe um update só. O reenvio para na
décima tentativa.

O filho só é criado pela action (`internal create`) e não tem update nem delete, porque histórico
de retorno não se altera.

São dois bindings: OData V4 UI para acompanhar os envios e OData V4 Web API para o consumidor,
com usuário técnico via communication arrangement.

## Como subir

Pacote `ZRAP04_EVENT_JLC` debaixo de `ZLOCAL`, pull pelo abapGit e o
[adt/MANUAL.md](adt/MANUAL.md) para os dois bindings, o event binding e o communication scenario.
O MANUAL também traz um exemplo de chamada HTTP do callback, com CSRF token e If-Match.

## Testes

10 testes ABAP Unit via EML com as tabelas dubladas, todos com `COMMIT ENTITIES RESPONSE`:
inicialização, retorno com sucesso, mesmo `MensagemId` em duas LUWs e no mesmo buffer,
`reenviar` habilitado só em falha, reenvio de fato (tentativa 2, status P), teto de tentativas,
`MensagemId` vazio indo para failed sem voltar no result, retorno atrasado e dois retornos do
mesmo envio na mesma chamada. O disparo do evento e a entrega ao broker não dá para cobrir em
teste unitário.

## Consumidor em CAP

O outro lado da coreografia está em
[sap-cap-event-consumer](https://github.com/JoaoConrado/sap-cap-event-consumer): uma extensão
side-by-side em CAP que assina o EnvioSolicitado, guarda cada evento num inbox idempotente e
chama o registrarRetorno de volta com um MensagemId estável por resultado.

## Com Event Mesh e iFlow

Sem broker na trial (ainda vou confirmar), o evento é disparado e descartado, e o callback é
testado à mão. Com Event Mesh entram o arrangement `SAP_COM_0092` e o topic
`zjlc.trilha.Envio.Solicitado.v1`, sem mudar uma linha de ABAP. O iFlow assina a fila pelo
adapter AMQP, processa e chama a action de volta. O `MensagemId` precisa ser estável por
resultado, senão a idempotência não protege contra o retry do próprio iFlow.

## Situação

Escrito antes de ativar na trial. Os pontos mais incertos são a sintaxe do `RAISE ENTITY EVENT`
em strict 2, o `with full data` e o `internal create` na associação; está tudo no fim do
MANUAL. As views filtram por quem criou o envio, e o usuário técnico do consumidor enxerga
tudo por um objeto de autorização dado pelo communication scenario (explicado no MANUAL).
