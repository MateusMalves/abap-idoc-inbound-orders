# ABAP IDoc / ALE — Inbound ORDERS com idempotência (SD)

Recebimento de pedido via **IDoc `ORDERS`** desenhado como ele deve ser: o IDoc é uma **mensagem**, não um documento — então o handler é idempotente, o status que ele devolve (`53` postado / `51` erro de aplicação) é uma decisão explícita, e reprocessar o mesmo IDoc nunca cria um segundo pedido. É a disciplina de mensageria/DLQ aplicada ao vocabulário ALE: segmento é schema, qualificador é discriminador, status é estado da fila, e `BD87` sem corrigir a causa é loop, não recuperação.

Projeto da trilha SAP ABAP — degrau **IDoc / ALE (conceitual)**, depois da base clássica, CDS, upload, BAPI, BAdI, BDC e SmartForms. SAP em formação, engenharia sênior: a bagagem de quem já operou fila com dead-letter e consumidor idempotente em Python aplicada a ABAP, sem se vender como experiente em SAP.

## A pergunta que ele responde

> Como receber um `ORDERS` inbound de um jeito que reprocessamento (`BD87`/`RBDMANI2`) e reenvio do parceiro sejam seguros — e como decidir, a partir do status, se um IDoc espera, reprocessa, precisa de correção antes, ou para de ser tocado?

## Como funciona

```
EDIDC + EDIDD (registro de controle + segmentos crus)
  → ZCL_SD_IDOC_ORDERS_PARSER   segmentos/qualificadores/hierarquia
        → snapshot validado + achados E/W + fingerprint de conteúdo
  → ZCL_SD_IDOC_INBOUND_HANDLER parse → idempotência → criação
        ZIF_SD_IDOC_ORDER_STORE    já vi esse PO? mesmo conteúdo?
        ZIF_SD_IDOC_ORDER_CREATOR  cria no máximo uma vez
        → status 53/51 + mensagens pro registro de status (EDIDS)
  → ZCL_SD_IDOC_STATUS_POLICY   status + tentativas → decisão
  → ZSD_IDOC_MONITOR            EDIDC/EDIDS → decisão por IDoc
```

| Objeto | Papel |
|---|---|
| `ZCL_SD_IDOC_ORDERS_PARSER` | Lê `E1EDK01` (cabeçalho), `E1EDK02/001` (PO do cliente = chave de idempotência), `E1EDK14/006·007·008` (área de vendas), `E1EDKA1` (`AG`/`WE`), `E1EDP01` (itens) e `E1EDP19` (material, ligado ao item por `PSGNUM`, não por posição). Validação com severidade, segmento desconhecido vira aviso (compatibilidade), quantidade não numérica vira achado — nunca dump. Puro, zero banco |
| `ZCL_SD_IDOC_INBOUND_HANDLER` | Orquestra fail-closed: erro de parse nem pergunta ao store; store é perguntado antes do creator; creator roda no máximo uma vez e só pra conteúdo nunca visto. Sem PO do cliente, **não posta** — sem chave de idempotência, reprocessar duplicaria o pedido |
| `ZIF_SD_IDOC_ORDER_STORE` | A consulta de idempotência com quatro respostas: `NOT_FOUND`, `SAME` (reenvio idêntico → `53` sem criar), `DIFFERENT` (mesmo PO, conteúdo mudou → `51`, decisão humana), `UNKNOWN` (existe, conteúdo não comparável → assume duplicado, não cria) |
| `ZCL_SD_IDOC_VBAK_STORE` | Implementação real via `VBAK-BSTNK`: prova existência, não identidade de conteúdo → hit é `UNKNOWN`. Limites ditos no código (truncamento de `BSTNK`, unicidade é acordo com o parceiro, versão produtiva é tabela Z na mesma LUW) |
| `ZCL_SD_IDOC_BAPI_CREATOR` | Implementação real via `BAPI_SALESORDER_CREATEFROMDAT2`: `BAPIRET2` decide (nunca `sy-subrc`), commit só com retorno limpo + número de documento, rollback em qualquer erro. Conversões tratadas: ALPHA em parceiro/material, unidade ISO→SAP via `T006`, moeda ISO não forçada, `AUART` é configuração — nunca copiado do `BSART` do cliente |
| `ZCL_SD_IDOC_STATUS_POLICY` | Classifica status inbound/outbound em `DONE`/`WAIT`/`REPROCESS`/`FIX_FIRST`/`MANUAL`/`UNKNOWN`, conta tentativas no histórico `EDIDS` e escala pra manual quando o orçamento de retry acaba |
| `ZSD_IDOC_MONITOR` | Monitor somente-leitura: `EDIDC` + histórico `EDIDS` em duas queries set-based, decisão da policy ao lado de cada IDoc. Reprocessar continua onde o SAP põe (`BD87`, `RBDMANI2`, `RBDAPP01`, `RSEOUT00`) |

## Idempotência é o desenho, não um detalhe

Reprocessamento é normal em ALE: `BD87`, `RBDMANI2` e reenvio do parceiro entregam o mesmo IDoc de novo. Então:

- **Mesmo PO + mesmo fingerprint** → `53`, duplicado reportado, nada criado. O fingerprint é a identidade canônica do conteúdo (parceiro, referência, moeda, itens ordenados): distingue reenvio inofensivo de PO reaproveitado com itens diferentes.
- **Mesmo PO + conteúdo diferente** → `51`. Nem sobrescreve, nem duplica: quem decide é gente, porque as duas automações possíveis estão erradas metade das vezes.
- **Existe mas não dá pra comparar** (`VBAK`) → assume duplicado. Pedido faltando se recupera; pedido duplicado entrega duas vezes.
- **Sem PO do cliente** → `51`, mesmo com parse válido. O parser avisa; o handler bloqueia. Sem chave, a segunda execução não distingue reenvio de pedido novo.

## Status não é semáforo

| Situação | Categoria | Por quê |
|---|---|---|
| Inbound `53` | `DONE` | documento postado |
| Inbound `64`/`62`/`50` | `WAIT` | fila não drenou (`RBDAPP01`); não é erro ainda, e reprocessar corre contra o fluxo normal |
| Inbound `51`/`52` | `FIX_FIRST` | a aplicação rejeitou: sem corrigir dado/cadastro/customizing, `BD87` reproduz o mesmo erro |
| Inbound `56` | `FIX_FIRST` | perfil de parceiro (`WE20`), o dado não é o problema |
| Inbound `60`/`61` | `FIX_FIRST` | sintaxe/conversão: mapping ou versão de segmento |
| Inbound `68` | `MANUAL` | o sistema já decidiu que não processa mais |
| Outbound `03`/`12` | `DONE` | passado pra porta/dispatch OK (confirmação de entrega é o ack do parceiro, não esse status) |
| Outbound `30` | `WAIT` | pronto pra dispatch, esperando `RSEOUT00` |
| Outbound `02`/`11`/`27` | `REPROCESS` | a classe genuinamente transitória: porta/RFC fora do ar. Retry faz sentido **depois** que o canal volta |
| Tentativas ≥ limite | `MANUAL` | o que está errado não é transitório; retry automático só enche o `EDIDS` |

`FIX_FIRST` não é `reprocessable` na policy de propósito: "corrigi" é uma afirmação humana, não algo que o status sozinho possa garantir.

## O que existe num sistema real (documentado, não criado aqui)

Este repo é o núcleo testável + adaptadores. Num sistema de prática, o entorno ALE que o cerca se monta assim — e nada disso é fingido aqui:

- **Perfil de parceiro** (`WE20`): parceiro `KU`, tipo de mensagem `ORDERS`, código de processo inbound apontando pra função que chama o handler e escreve os status retornados na tabela `IDOC_STATUS` do processo. É essa função — não o handler — que grava `EDIDS`.
- **Porta e destino RFC** (`WE21`/`SM59`) pro outbound, **modelo de distribuição** (`BD64`) quando é ALE entre sistemas, **acordo de mapping** com o parceiro definindo qualificador de material (`E1EDP19`), formato de parceiro e unicidade do PO.
- **Conversões**: moeda ISO (`E1EDK01-CURCY`) e unidade ISO (`MENEE`) são códigos ISO, não códigos SAP — unidade é traduzida via `T006` aqui; moeda fica com a determinação padrão até haver decisão de negócio + `TCURC`.
- **Layouts de segmento** espelham a definição standard pros campos lidos; confirmar em `WE31`/`SE11` no sistema alvo antes de uso produtivo, e o qualificador de material contra o acordo com o parceiro.
- Alternativa standard: o processo inbound standard (`IDOC_INPUT_ORDERS`, código `ORDE`) já cria pedido de `ORDERS`. Este projeto existe pra mostrar o desenho — validação própria, idempotência explícita, decisão de status — que um requisito real (regra do cliente, dedupe por PO, monitoramento) pediria por cima ou no lugar dele.

## Estrutura

```
src/
  zcl_sd_idoc_orders_parser.clas.abap          " segmentos → snapshot + fingerprint
  zcl_sd_idoc_orders_parser.clas.testclasses.abap   " 18 testes
  zcl_sd_idoc_inbound_handler.clas.abap        " idempotência + decisão 53/51
  zcl_sd_idoc_inbound_handler.clas.testclasses.abap " 8 testes (fakes)
  zcl_sd_idoc_status_policy.clas.abap          " status → decisão operacional
  zcl_sd_idoc_status_policy.clas.testclasses.abap   " 11 testes
  zif_sd_idoc_order_store.intf.abap            " contrato de idempotência
  zif_sd_idoc_order_creator.intf.abap          " contrato de criação
  zcl_sd_idoc_vbak_store.clas.abap             " lookup real em VBAK
  zcl_sd_idoc_bapi_creator.clas.abap           " BAPI_SALESORDER_CREATEFROMDAT2
  zsd_idoc_monitor.prog.abap                   " monitor read-only EDIDC/EDIDS
EXPLICACAO.md                                  " conceito a conceito, SQL/Python
CHANGELOG.md
abaplint.json                                  " lint estático
.github/workflows/abaplint.yml                 " CI: abaplint a cada push/PR
```

Nomes de arquivo no padrão abapGit, prontos para importar num sistema de prática.

## Validação — e o limite dela, dito plainamente

- Lint estático com [abaplint](https://abaplint.org): **0 issues** (local e na CI), sintaxe ABAP 7.54.
- **Nada foi executado num sistema SAP** (produtivo nem de prática): não há sistema ligado neste ambiente. CI verde significa ABAP bem-formado e parseável, **não** IDoc postado. Os 37 testes ABAP Unit também não rodaram.
- **Nenhum IDoc foi criado, recebido ou reprocessado**, nenhum perfil de parceiro configurado, nenhuma BAPI chamada. Os testes montam segmentos nos offsets reais de `SDATA` e provam parser/policy/handler com fakes — é o máximo que dá pra provar sem sistema, e está dito como tal.
- Com um sistema de prática: importar via abapGit, conferir layouts em `WE31`, criar parceiro em `WE20` com processo inbound chamando o handler, mandar um `ORDERS05` de teste (`WE19`), conferir `53` + pedido criado, reprocessar o mesmo IDoc em `BD87` e conferir que **nenhum** segundo pedido nasce, e rodar os 37 testes.

## Limitações conhecidas

- **Sem função de processo inbound.** O handler devolve a decisão de status; quem grava `EDIDS` é a FM do código de processo, que não existe neste repo. Sem ela, nada aqui recebe IDoc de verdade.
- **Idempotência via `VBAK` é existência, não identidade.** Sem tabela Z com fingerprint na mesma LUW, `SAME`/`DIFFERENT` não são alcançáveis no adaptador real (só `UNKNOWN`), e duas execuções paralelas do mesmo IDoc têm uma janela de corrida que só chave única fecha.
- **Escopo de segmentos é o núcleo do pedido.** Condições de preço (`E1EDP05`), datas (`E1EDK03`/`E1EDP03`), textos e totais são reconhecidos e ignorados, não mapeados: preço e data vêm da determinação standard. Parceiro que manda preço no IDoc exige mapping próprio.
- **Sem confirmação de saída.** Nada de `ORDRSP`/ack pro parceiro: responder é outro tipo de mensagem, outro acordo.
- **Monitor é lista, não ALV interativo**, e não reprocessa — de propósito (ver acima), mas num projeto real ele ganharia navegação pro `WE02` e filtro por parceiro.

> Honestidade de escopo: projeto de estudo da trilha SAP ABAP, de quem está estudando SAP ABAP/CDS/RAP (em formação, ainda sem trabalho em SAP) com experiência prévia longa em backend Python, banco de dados e DevOps/Cloud. Não executado em sistema SAP produtivo nem de prática; nenhum IDoc foi processado.
