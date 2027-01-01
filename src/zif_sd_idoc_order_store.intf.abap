*&---------------------------------------------------------------------*
*& Interface ZIF_SD_IDOC_ORDER_STORE
*&---------------------------------------------------------------------*
*& The idempotency lookup: has this partner already sent us
*& an order with this external reference, and was it the
*& same content? Inbound IDocs get reprocessed (BD87) and
*& partners re-send; without this check both create a
*& second sales order for the same customer PO.
*&
*& Four answers, deliberately not a boolean:
*&  NOT_FOUND  - never seen, create it.
*&  SAME       - seen with identical fingerprint: harmless
*&               re-send, report success, create nothing.
*&  DIFFERENT  - same PO number, changed content: a human
*&               decides, never silently overwrite or dup.
*&  UNKNOWN    - an order with this reference exists but the
*&               store cannot compare content (e.g. lookup
*&               by VBAK-BSTNK only): assume duplicate and
*&               create nothing, because a missing order is
*&               recoverable and a duplicated one ships twice.
*&---------------------------------------------------------------------*
INTERFACE zif_sd_idoc_order_store
  PUBLIC.

  CONSTANTS co_not_found TYPE string VALUE 'NOT_FOUND'.
  CONSTANTS co_same      TYPE string VALUE 'SAME'.
  CONSTANTS co_different TYPE string VALUE 'DIFFERENT'.
  CONSTANTS co_unknown   TYPE string VALUE 'UNKNOWN'.

  TYPES: BEGIN OF ty_existing,
           state        TYPE string,
           order_number TYPE string,
           message      TYPE string,
         END OF ty_existing.

  METHODS find_existing
    IMPORTING
      iv_partner       TYPE string
      iv_external_ref  TYPE string
      iv_fingerprint   TYPE string
    RETURNING
      VALUE(rs_existing) TYPE ty_existing.
ENDINTERFACE.
