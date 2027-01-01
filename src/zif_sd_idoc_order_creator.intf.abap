*&---------------------------------------------------------------------*
*& Interface ZIF_SD_IDOC_ORDER_CREATOR
*&---------------------------------------------------------------------*
*& Creates the sales order from a validated snapshot. The
*& real implementation calls BAPI_SALESORDER_CREATEFROMDAT2
*& (ZCL_SD_IDOC_BAPI_CREATOR); tests use a fake, so the
*& handler's idempotency and status logic is proven without
*& a BAPI ever running.
*&
*& Contract: success means the order exists and is committed
*& by the implementation. Failure means nothing was created
*& (rolled back) and messages say why, in BAPIRET2 terms.
*& The handler never commits on the creator's behalf and
*& never guesses from sy-subrc.
*&---------------------------------------------------------------------*
INTERFACE zif_sd_idoc_order_creator
  PUBLIC.

  TYPES ty_messages TYPE STANDARD TABLE OF string
    WITH EMPTY KEY.

  TYPES: BEGIN OF ty_create_result,
           success      TYPE abap_bool,
           order_number TYPE string,
           messages     TYPE ty_messages,
         END OF ty_create_result.

  METHODS create_order
    IMPORTING
      is_order          TYPE zcl_sd_idoc_orders_parser=>ty_order
    RETURNING
      VALUE(rs_result)  TYPE ty_create_result.
ENDINTERFACE.
