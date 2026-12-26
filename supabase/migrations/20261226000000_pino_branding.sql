-- Nome visível do app passou a ser Pino. A mensagem de idade mínima
-- é exibida ao usuário; bundle ids e schemes continuam radarfamiliar.
create or replace function public.enforce_adult_birth_date()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  if new.birth_date is not null then
    if new.birth_date > current_date - interval '18 years' then
      raise exception 'underage' using errcode = 'P0001',
        hint = 'O Pino é só para maiores de 18 anos no momento.';
    end if;
    if new.birth_date < date '1900-01-01' then
      raise exception 'invalid_birth_date' using errcode = 'P0001';
    end if;
  end if;
  return new;
end;
$$;
