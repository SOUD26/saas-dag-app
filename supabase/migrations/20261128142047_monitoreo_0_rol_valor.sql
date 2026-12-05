-- Rol "Monitoreo": el valor de enum va en migración aparte (no se puede usar en la misma transacción).
alter type public.app_role add value if not exists 'monitoreo';
