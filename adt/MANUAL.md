# Passos manuais no ADT

O gerador abapGit usado neste repositório não serializa metadata extension (DDLX), access
control (DCLS), objeto de autorização, service binding (SRVB), event binding (EVTB) nem
communication scenario. Esses objetos são criados no
ADT; os fontes que existem estão nesta pasta e o resto está descrito abaixo.

## Ordem

1. Pull do repositório no pacote `ZRAP04_EVENT_JLC` (subpacote de `ZLOCAL`).
2. Ativar na ordem: classe de mensagem `ZENVIO_JLC` (vem no pull), domínio
   `ZD_STATUS_INTEG_JLC` e data element `ZE_STATUS_INTEG_JLC`,
   tabelas `ZTENVIO_JLC` e `ZTRETORNO_JLC`, abstract entities `ZDT_ENVIO_EVT_JLC` e
   `ZDT_RETORNO_JLC`, `ZI_STATUSINTVH_JLC`, `ZI_RETORNO_JLC` e `ZI_ENVIO_JLC` (juntas, uma
   referencia a outra), projeções `ZC_RETORNO_JLC` e `ZC_ENVIO_JLC` (juntas). As quatro views de envio e retorno
   estão com `#CHECK`: o aviso de "access control ausente" some no passo 2b.
   - 2a. Índice único em `ZTRETORNO_JLC` (seção "Índice único do MensagemId").
   - 2b. Objeto de autorização e access controls (seção "Access control").
3. Behavior definitions: ativar `ZI_ENVIO_JLC` e depois `ZC_ENVIO_JLC`. Não há tabela de
   draft neste projeto.
4. Behavior pool `ZBP_I_ENVIO_JLC`: ativar.
5. Metadata extensions: *New > Other ABAP Repository Object > Metadata Extension*, uma para
   cada arquivo `*.ddlx.asddlxs`, colando o conteúdo.
6. Service definition `ZSFSD_ENVIO_JLC`: ativar.
7. Service bindings (*New > Service Binding*, service definition `ZSFSD_ENVIO_JLC`):

   | Nome | Binding type | Uso |
   |---|---|---|
   | `ZSBD_ENVIO_O4_JLC` | OData V4 - UI | Fiori Elements (preview, monitor dos envios) |
   | `ZSBD_ENVIO_API_JLC` | OData V4 - Web API | Consumidor técnico (iFlow do CPI) chamar o callback |

   Ativar os dois e clicar em Publish em cada um. O Web API não tem preview Fiori; o teste
   é por HTTP (seção "Chamada do callback").
8. Event binding (seção abaixo).
9. Communication scenario / arrangement (seções abaixo), só quando houver consumidor real.

## Índice único do MensagemId

Decidi que o `MensagemId` é único no sistema inteiro, não só dentro de um envio: é o id da
mensagem do consumidor, e um retorno repetido apontando para outro envio por engano também tem
de ser reconhecido como "já processado". A action já checa banco, buffer do envio e o próprio
lote; o que escapa é corrida entre duas LUWs paralelas, ou o mesmo id em envios diferentes da
mesma LUW. Para isso fica o índice:

- Abrir `ZTRETORNO_JLC` no ADT e criar um índice secundário `ZMI`, único, com os campos
  `MANDT` e `MENSAGEM_ID`. Ativar.

Com o índice, a LUW que perder a corrida cai no save (erro de banco, não mensagem amigável); o
consumidor tenta de novo e recebe "já processado". Como criar o índice no ADT do ABAP
Environment está em "Pontos a confirmar".

## Access control

As views filtram por dono: o usuário de negócio vê só os envios que criou
(`CreatedBy = aspect user`) e os retornos deles (`_Envio.CreatedBy`). As projeções herdam a
regra das interfaces.

O problema é o consumidor: o usuário técnico do communication arrangement não criou nenhum
envio e, só com essa regra, o `GET ... $filter=CorrelationId` do callback volta vazio. Pensei
em duas saídas:

- Privileged access: não serve aqui. `WITH PRIVILEGED ACCESS` é coisa de EML; a Web API é
  OData e passa pelo DCL normalmente.
- Objeto de autorização via `pfcg_auth`: escolhi esta. A regra vira "criou o envio OU tem a
  autorização `ZENVIO_JLC` com `ACTVT = 03`", e a autorização vai para o usuário técnico pelo
  communication scenario. O usuário de negócio não recebe esse objeto, então continua vendo só
  os dele.

Passos:

1. *New > Authorization Object*: `ZENVIO_JLC`, descrição "Envio de integração - leitura API",
   campo `ACTVT` (padrão, não precisa criar) com a atividade `03` permitida.
2. *New > Access Control*, um para cada `*.dcls.asdcls` desta pasta: `ZI_ENVIO_JLC`,
   `ZI_RETORNO_JLC`, depois `ZC_ENVIO_JLC` e `ZC_RETORNO_JLC`. Ativar.
3. No communication scenario `ZRAP04_ENVIO_API_JLC` (seção abaixo), aba de autorizações do
   inbound service: adicionar `ZENVIO_JLC` com `ACTVT = 03`.

Se a trial não deixar criar objeto de autorização, tirar a linha `or ( ) = aspect pfcg_auth(...)`
dos dois DCLs de interface e testar o callback com o próprio usuário que criou o envio.

O DCL não vale para o EML `IN LOCAL MODE` do behavior pool nem para os testes unitários, que
leem a tabela dublada: o comportamento do BO não muda.

## Event binding

*New > Other ABAP Repository Object > Business Services > Event Binding*.

| Campo | Valor |
|---|---|
| Nome | `ZEVB_ENVIO_JLC` |
| Descrição | Evento - envio de integração solicitado |
| Namespace | `zjlc.trilha` |
| Business object | `Envio` |
| Business object operation | `Solicitado` |

Depois de criar, em Events adicionar:

| Campo | Valor |
|---|---|
| Version | 1 (minor 0) |
| Entity name | `ZI_ENVIO_JLC` |
| Entity event name | `ENVIOSOLICITADO` (`EnvioSolicitado`) |

Ativar. O ADT mostra o type gerado, no formato
`zjlc.trilha.Envio.Solicitado.v1` (formato exato a confirmar na tela). É esse type que o
consumidor assina no broker (topic/subscription no Event Mesh).

Sem broker configurado o evento é disparado e descartado sem erro; o BO funciona igual. Para
ver o evento sem broker, a trial pode ter o Event Monitor (ver "Pontos a confirmar").

## Communication scenario: Web API (inbound)

O binding `ZSBD_ENVIO_API_JLC` sozinho não fica acessível para um sistema externo. No ABAP
Environment o acesso técnico é:

1. *New > Other > Communication Management > Communication Scenario*: `ZRAP04_ENVIO_API_JLC`
   (communication scenario segue a regra de nome de objeto de repositório; confirmar limite de
   caracteres na tela).
2. Na aba Inbound, adicionar o inbound service gerado pelo binding Web API (algo como
   `ZSBD_ENVIO_API_JLC_IWSG`; nome a confirmar após o Publish). Tipo de autenticação: usuário
   e senha básico (trial) ou certificado/OAuth. Na aba de autorizações, o objeto
   `ZENVIO_JLC` com `ACTVT = 03` (seção "Access control").
3. Publish Locally no scenario.
4. No Fiori launchpad do sistema (app *Communication Systems*): criar o sistema
   `CPI_JLC` com um inbound communication user.
5. App *Communication Arrangements*: novo arrangement a partir de `ZRAP04_ENVIO_API_JLC`,
   apontando para o sistema `CPI_JLC`. A tela mostra a URL do serviço e o usuário técnico.

A confirmar na trial: se o usuário da trial tem acesso aos apps de communication
management (em algumas trials o catálogo vem restrito). Se não houver, o callback só pode ser
testado com o próprio usuário via binding UI (mesmo `$metadata`, sem usuário técnico).

## Communication arrangement do Event Mesh (SAP_COM_0092)

Para o evento sair do sistema é preciso um Event Mesh (ou Advanced Event Mesh) e o
arrangement com o scenario `SAP_COM_0092` (Enterprise Event Enablement), usando a service
key do Event Mesh. Depois, no app *Enterprise Event Enablement - Configure Channel Binding*,
associar o canal ao topic `zjlc.trilha.Envio.Solicitado.v1`.

A confirmar: disponibilidade do Event Mesh e do `SAP_COM_0092` na conta trial. Se não houver,
o projeto fica no nível "evento disparado e testado localmente", e a coreografia completa vira
exercício para uma conta com entitlement.

## Chamada do callback (Web API)

O consumidor recebe o evento, faz o trabalho e chama de volta a action `registrarRetorno`.

### 1. Buscar o CSRF token

Toda operação de escrita em OData exige o token. Um GET qualquer com o cabeçalho
`x-csrf-token: fetch` devolve o token no cabeçalho de resposta e um cookie de sessão; os dois
têm de ir juntos no POST.

```
GET /sap/opu/odata4/sap/zsbd_envio_api_jlc/srvd_a2x/sap/zsfsd_envio_jlc/0001/Envio?$filter=CorrelationId eq '<correlation-id>'
x-csrf-token: fetch
Authorization: Basic <usuario-tecnico>
```

O `$filter` por `CorrelationId` serve também para achar o `EnvioUuid` se o payload do evento
não trouxer a chave (ver "Pontos a confirmar"). Guardar da resposta:

- cabeçalho `x-csrf-token`;
- cookies (`Set-Cookie`);
- `@odata.etag` da instância (vai no `If-Match`).

A base da URL (`/sap/opu/odata4/sap/<binding>/srvd_a2x/sap/<srvd>/0001/`) é a que o service
binding mostra depois do Publish; o trecho `srvd_a2x` é o padrão de Web API e deve ser
confirmado na tela do binding.

### 2. POST na action

```
POST .../0001/Envio(EnvioUuid=<uuid>)/com.sap.gateway.srvd_a2x.zsfsd_envio_jlc.v0001.registrarRetorno
Content-Type: application/json
x-csrf-token: <token do passo 1>
If-Match: <@odata.etag do passo 1>
Cookie: <cookies do passo 1>

{
  "MensagemId": "9f1c2b4e-0d5a-4c2e-9a77-1f0e6b3c8d21",
  "Tentativa": 1,
  "Sucesso": true,
  "Mensagem": "Recebido e processado pelo destino"
}
```

Formato exato do path a confirmar no `$metadata`. O nome qualificado da action segue o
namespace do serviço (`com.sap.gateway.srvd.zsfsd_envio_jlc.v0001` para binding UI;
`com.sap.gateway.srvd_a2x.zsfsd_envio_jlc.v0001` é o esperado para Web API). Procurar no
`$metadata` o `<Action Name="registrarRetorno" IsBound="true">` e o atributo `Namespace` do
`<Schema>`. O formato da chave no path (`EnvioUuid=<uuid>` sem aspas, por ser `Edm.Guid`) também
deve ser conferido.

- ETag (`If-Match`): o BO tem `etag master LocalLastChangedAt`. Sem `If-Match` (ou com
  valor velho) a chamada falha com 428/412. Em retry do consumidor, buscar o ETag de novo antes
  do POST. `If-Match: *` desliga a checagem; aceitável para o callback (a idempotência é
  garantida pelo `MensagemId`), mas confirmar se o serviço aceita.
- `Tentativa` é a que veio no evento. Só o retorno da tentativa vigente muda o status; o de
  tentativa antiga é gravado como histórico e o status fica como está. `O` é estado final:
  depois dele, qualquer retorno novo vira só histórico.
- Respostas esperadas: 200 com a instância no corpo. Retorno repetido também volta 200, com
  mensagem de informação no cabeçalho `sap-messages` ("Retorno ... já processado"); idem para
  retorno atrasado e retorno depois de `O`. `MensagemId` vazio, `Tentativa` zerada ou maior que
  a atual voltam 400.
- Mais de um retorno para o mesmo envio no mesmo POST (batch): todos viram histórico e um só
  update de status; se algum for da tentativa vigente com sucesso, o status vai para `O`.

## Reenvio

`reenviar` só vale com status `F` e até a tentativa 10. Depois disso a action fica
desabilitada e, chamada direto, devolve erro pedindo um novo envio. O teto existe porque
`Tentativas` é INT1 e porque dez falhas seguidas não se resolvem reenviando.

## Testes unitários

Rodar `ZBP_I_ENVIO_JLC` com *Run As > ABAP Unit Test*. Conferir na saída que os dez métodos
aparecem (`criar_inicializa_pendente`, `retorno_sucesso_vira_ok`, `retorno_repetido_banco`,
`retorno_repetido_buffer`, `reenviar_so_com_falha`, `reenviar_apos_falha`,
`reenviar_respeita_teto`, `retorno_sem_msgid_falha`, `retorno_atrasado_ignora`,
`dois_retornos_mesmo_envio`). Resultado vazio não conta como verde. Que a `save_modified`
dispara o evento não tem teste: só dá para ver em sistema (debugger ou Event Monitor).

## Pontos a confirmar na trial

Nada disto foi ativado. O que não foi verificado:

- `association _Retorno { internal create; }` no BDEF. Se o compilador recusar `internal`
  em create por associação, trocar para `{ create; }` e manter a projeção só com
  `use association _Retorno;` (sem `create`), o que já impede a criação pela API.
- `RAISE ENTITY EVENT ... FROM lt_evento` com tabela do tipo
  `TABLE FOR EVENT zi_envio_jlc~EnvioSolicitado` e componentes `%key`/`%param`. Sintaxe baseada
  na documentação de business events; conferir se em `strict ( 2 )` o componente esperado é
  `%key` ou `%tky`.
- `managed with additional save with full data` no cabeçalho do BDEF (ordem das palavras e
  disponibilidade na release da trial). A premissa é que `update-envio` passa a trazer todos
  os campos e que `%control` continua marcando só os alterados. Se a sintaxe for recusada,
  voltar para `managed with additional save` e, na `save_modified`, ler `CorrelationId`,
  `NotaNum` e `Destino` com `SELECT` em `ztenvio_jlc` pelas chaves de `update-envio`.
- `create-envio` em `save_modified` trazendo os campos preenchidos pela determination
  (CorrelationId, Tentativas). A premissa é que o create chega com o estado final da instância.
- `%control-Tentativas` em `update-envio` como sinal de reenvio. Se o framework fundir o
  update da determination no create (esperado), o create não gera evento duplicado. Conferir no
  debugger que criar um envio dispara um único evento.
- `%action-reenviar` / `%action-registrarRetorno` no resultado de
  `get_global_authorizations`. Em `authorization master ( global )` as actions entram na
  autorização global; se os componentes não existirem, remover os dois `IF`.
- Payload do evento. A expectativa é que o CloudEvent leve a chave da entidade
  (`EnvioUuid`) além do parâmetro. Se não levar, o consumidor localiza a instância por
  `$filter=CorrelationId eq '...'` antes do callback (exemplo acima).
- Evento em teste unitário. Sem event binding ativo o `RAISE` não deve falhar; se o teste
  quebrar no commit por causa do evento, avaliar `cl_botd_txbufdbl_bo_test_env` ou isolar o
  disparo.
- Lock em teste unitário. As actions pedem lock da instância; o pressuposto é que o lock
  genérico do managed funciona com o `cl_osql_test_environment` ativo.
- `( ) = aspect pfcg_auth( ZENVIO_JLC, ACTVT = '03' )` sem mapeamento de campo no DCL, e a
  aba de autorizações do inbound service no communication scenario da trial.
- Criação de índice secundário de tabela pelo ADT no ABAP Environment (editor de tabela ou
  *New > Database Table Index*, a ver na tela).
- Mesmo envio duas vezes no `keys` de uma action: a premissa é que o framework repassa as duas
  linhas ao handler (por isso o agrupamento por envio). Se recusar antes, o teste
  `dois_retornos_mesmo_envio` precisa virar duas chamadas.
- `new_message` com `v1` do tipo `i` (teto de tentativas) e `int1`; se reclamar, passar
  `CONV string( ... )`.
- Communication scenario, inbound service do Web API e `SAP_COM_0092` na trial (acima).
- Event Monitor (app de monitoramento de eventos do ABAP Environment) na trial.
- Idioma original `P` e `ABAP_LANGU_VERSION` dos XMLs de BDEF: mesmas observações do
  abap-rap-managed-draft (`ABAP_LANGU_VERSION` já está `5`; trocar o idioma para `E` se o pull recusar).
