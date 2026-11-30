-- Formulário de pedido para clientes (29/11/2026)
-- Os clientes enviam o pedido pelo formulário público (pedido.html), sem login.
-- O pedido chega na tabela "solicitacoes", que só a equipe consegue ler, alterar ou apagar.
-- Ninguém de fora consegue ler nada: o formulário só pode chamar a função enviar_pedido,
-- que confere os dados, limita a quantidade de envios e devolve um número de protocolo.

create table public.solicitacoes (
  id text primary key default gen_random_uuid()::text,
  data jsonb not null default '{}'::jsonb,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now(),
  atualizado_por uuid default auth.uid()
);
alter table public.solicitacoes enable row level security;
create index solicitacoes_criado_em on public.solicitacoes (criado_em);
create index solicitacoes_telefone on public.solicitacoes ((data ->> 'telefone'), criado_em);

-- Só a equipe lê, altera e apaga. Não há regra de inserção: só a função abaixo insere.
create policy "equipe le" on public.solicitacoes for select to authenticated using ((select privado.eh_da_equipe()));
create policy "equipe altera" on public.solicitacoes for update to authenticated using ((select privado.eh_da_equipe())) with check ((select privado.eh_da_equipe()));
create policy "equipe apaga" on public.solicitacoes for delete to authenticated using ((select privado.eh_da_equipe()));
revoke all on public.solicitacoes from anon;
revoke insert, truncate, references, trigger on public.solicitacoes from authenticated;

create trigger marcar_atualizacao before update on public.solicitacoes
  for each row execute function public.marcar_atualizacao();
alter publication supabase_realtime add table public.solicitacoes;

-- Envio do formulário
create or replace function public.enviar_pedido(dados jsonb)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  tel text;
  nome text;
  limpo jsonb;
  protocolo text;
  n_crianca integer;
begin
  if dados is null or jsonb_typeof(dados) <> 'object' then
    raise exception 'Pedido inválido' using errcode = '22023';
  end if;
  if octet_length(dados::text) > 30000 then
    raise exception 'Pedido grande demais' using errcode = '22023';
  end if;

  nome := btrim(coalesce(dados ->> 'responsavel', ''));
  tel := regexp_replace(coalesce(dados ->> 'telefone', ''), '\D', '', 'g');
  if char_length(nome) < 2 or char_length(nome) > 120 then
    raise exception 'Informe o nome do responsável' using errcode = '22023';
  end if;
  if char_length(tel) < 10 or char_length(tel) > 13 then
    raise exception 'Informe um WhatsApp com DDD' using errcode = '22023';
  end if;
  if jsonb_typeof(dados -> 'criancas') is distinct from 'array' then
    raise exception 'Informe a criança' using errcode = '22023';
  end if;
  n_crianca := jsonb_array_length(dados -> 'criancas');
  if n_crianca < 1 or n_crianca > 8 then
    raise exception 'Informe de 1 a 8 crianças' using errcode = '22023';
  end if;

  -- Limites contra envios em massa
  if (select count(*) from public.solicitacoes s
      where s.data ->> 'telefone' = tel and s.criado_em > now() - interval '1 hour') >= 5 then
    raise exception 'Você já enviou vários pedidos agora. Fale com a loja pelo WhatsApp.' using errcode = '54000';
  end if;
  if (select count(*) from public.solicitacoes s where s.criado_em > now() - interval '10 minutes') >= 40 then
    raise exception 'Muitos pedidos ao mesmo tempo. Tente de novo em alguns minutos.' using errcode = '54000';
  end if;

  -- Guarda só os campos conhecidos
  select coalesce(jsonb_object_agg(key, value), '{}'::jsonb) into limpo
  from jsonb_each(dados)
  where key in ('responsavel', 'email', 'criancas', 'entrega', 'pagamento', 'obs', 'estimativa', 'versao');

  protocolo := upper(substr(md5(gen_random_uuid()::text), 1, 6));
  insert into public.solicitacoes (data, atualizado_por)
  values (limpo || jsonb_build_object(
    'responsavel', nome,
    'telefone', tel,
    'protocolo', protocolo,
    'situacao', 'nova',
    'recebidoEm', to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
  ), null);
  return protocolo;
end;
$$;
revoke all on function public.enviar_pedido(jsonb) from public;
grant execute on function public.enviar_pedido(jsonb) to anon, authenticated;

-- A equipe marca a solicitação como importada ou descartada com a mesma função das outras tabelas
create or replace function public.mesclar_documento(tabela text, doc_id text, campos jsonb)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
declare n integer;
begin
  if tabela not in ('pedidos', 'clientes', 'config', 'solicitacoes') then
    raise exception 'Tabela inválida';
  end if;
  execute format('update public.%I set data = data || $1 where id = $2', tabela) using campos, doc_id;
  get diagnostics n = row_count;
  if n = 0 then
    raise exception 'Documento não encontrado' using errcode = 'P0002';
  end if;
end;
$$;
