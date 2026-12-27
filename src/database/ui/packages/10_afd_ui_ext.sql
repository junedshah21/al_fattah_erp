-- AFD_UI_EXT: optional page-header extension slot of Application 165858.
--
-- The global page (page 0) has a region "Page header extension" that is rendered only when header_enabled returns
-- true, and then shows header_html. This standard body never enables the slot and returns nothing, so the region is
-- not rendered at all: no markup, no space, no request. The application works the same with or without it.
--
-- An owner may install a separately reviewed body for this package. Re-running this script restores the standard
-- body (the slot is then off again).
create or replace package AFD_UI_EXT authid definer as
  -- true only when the current request may show a page-header extension
  function header_enabled return boolean;
  -- the extension's markup for the current page, escaped by the body that produces it; null when nothing is shown
  function header_html return clob;
end AFD_UI_EXT;
/

create or replace package body AFD_UI_EXT as
  function header_enabled return boolean is
  begin
    return false;
  end;

  function header_html return clob is
  begin
    return null;
  end;
end AFD_UI_EXT;
/
