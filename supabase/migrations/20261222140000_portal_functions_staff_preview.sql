-- A staff member who is signed in in the same browser reaches the database as "authenticated", not "anon". These functions are gated by the private link, date of birth and session, so they are safe for both.
GRANT EXECUTE ON FUNCTION public.portal_login(text,date), public.portal_logout(text), public.portal_overview(text), public.portal_send_message(text,text,text), public.portal_payment_link(text), public.portal_appt_respond(text,uuid,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.appt_link_view(text), public.appt_link_respond(text,text,text) TO authenticated;
