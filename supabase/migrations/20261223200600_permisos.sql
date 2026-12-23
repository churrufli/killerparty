-- La app solo puede llamar a las funciones de killer, y siempre con sesión.
revoke all on schema killer from public;
grant usage on schema killer to authenticated;
revoke execute on all functions in schema killer_privado from public;
revoke execute on all functions in schema killer from public;
grant execute on all functions in schema killer to authenticated;
