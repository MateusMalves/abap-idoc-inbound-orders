# Changelog

## 0.1.0 — 2027-01-01

- Degrau 11 da escada de cobertura SAP ABAP: IDoc / ALE conceitual.
- `ZCL_SD_IDOC_ORDERS_PARSER`: IDoc `ORDERS` inbound (controle `EDIDC` + segmentos `EDIDD`) → snapshot validado — `E1EDK01`, `E1EDK02/001` (PO do cliente), `E1EDK14/006·007·008` (área de vendas), `E1EDKA1` (`AG`/`WE`), `E1EDP01` + `E1EDP19` ligado por hierarquia (`PSGNUM`); severidade E/W, segmento desconhecido como aviso, fingerprint de conteúdo.
- `ZCL_SD_IDOC_INBOUND_HANDLER`: consumidor idempotente fail-closed — parse → chave de idempotência → store → creator no máximo uma vez; decisão de status `53`/`51` como valor, com mensagens pro registro de status. Sem PO do cliente não posta.
- `ZIF_SD_IDOC_ORDER_STORE` / `ZIF_SD_IDOC_ORDER_CREATOR`: contratos com quatro respostas de idempotência (`NOT_FOUND`/`SAME`/`DIFFERENT`/`UNKNOWN`); adaptadores reais `ZCL_SD_IDOC_VBAK_STORE` (existência via `VBAK-BSTNK` → `UNKNOWN`) e `ZCL_SD_IDOC_BAPI_CREATOR` (`BAPI_SALESORDER_CREATEFROMDAT2`, `BAPIRET2` decide, commit/rollback explícitos, ALPHA e unidade ISO→SAP via `T006`).
- `ZCL_SD_IDOC_STATUS_POLICY`: status inbound/outbound classificado em `DONE`/`WAIT`/`REPROCESS`/`FIX_FIRST`/`MANUAL`/`UNKNOWN`, tentativas contadas no histórico `EDIDS`, escalação pra manual ao fim do orçamento de retry.
- `ZSD_IDOC_MONITOR`: monitor somente-leitura sobre `EDIDC`/`EDIDS` com a decisão da policy por IDoc; reprocessamento documentado onde o SAP o põe (`BD87`/`RBDMANI2`/`RBDAPP01`/`RSEOUT00`), não simulado.
- Entorno ALE real (`WE20`, código de processo, `WE21`/`SM59`, `BD64`, acordo de mapping) documentado, não criado. 37 testes ABAP Unit escritos (não executados — sem sistema SAP); abaplint 0 issues.
