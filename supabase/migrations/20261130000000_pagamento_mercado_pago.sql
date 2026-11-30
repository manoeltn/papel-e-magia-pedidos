-- Pagamento pelo Mercado Pago (30/11/2026)
-- O cliente paga por Pix ou cartão numa página de pagamento (pedido/pagar.html?c=<código>).
-- Cada cobrança tem um código secreto e longo, que só quem recebeu o link conhece.
-- O valor é sempre calculado aqui no banco, nunca pelo navegador do cliente.
-- Quem fala com o Mercado Pago é a Edge Function "mercado-pago", com o token guardado
-- nos segredos do Supabase (MP_ACCESS_TOKEN). O token nunca fica no site nem no repositório.

-- 1. Preços do formulário (os mesmos de GRUPOS em pedido/index.html)
create table privado.precos_formulario (
  produto text primary key,
  nome text not null,
  preco numeric(10, 2) not null check (preco >= 0)
);
insert into privado.precos_formulario (produto, nome, preco) values
  ('kit-completo', 'Kit Volta às Aulas Completo', 265.00),
  ('glossy-p', 'Glossy Kit P', 35.90),
  ('glossy-m', 'Glossy Kit M', 63.90),
  ('glossy-g', 'Glossy Kit G', 79.90),
  ('vinil-p', 'Vinil Kit P', 40.00),
  ('vinil-m', 'Vinil Kit M', 69.90),
  ('vinil-g', 'Vinil Kit G', 89.90),
  ('termo', 'Etiquetas termocolantes', 55.90),
  ('tag', 'Tag de identificação', 12.90),
  ('tag-pvc', 'Tag de identificação em PVC', 15.90),
  ('squeeze', 'Squeeze de alumínio 500 ml', 79.90),
  ('squeeze-bico', 'Squeeze com bico automático', 89.90),
  ('agenda', 'Agenda 2027, 2 dias por página', 69.90),
  ('agenda-1dia', 'Agenda 2027, 1 dia por página', 89.90),
  ('kit-fofa', 'Kit Papelaria Fofa', 69.90),
  ('chaveiro', 'Chaveiro acrílico', 9.50),
  ('tabuada', 'Chaveiro Tabuada', 24.90),
  ('alfabeto', 'Chaveiro Alfabeto', 24.90),
  ('kit-higiene', 'Kit Higiene', 59.90),
  ('toalha', 'Toalha personalizada', 29.90);

-- Total dos produtos de um pedido do formulário, com os 10% de desconto até 31/12/2026
create or replace function privado.calcular_total(dados jsonb)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  k jsonb; i jsonb; pr numeric; q integer; sub numeric := 0; desc_ numeric := 0; qtd integer := 0;
begin
  for k in select * from jsonb_array_elements(coalesce(dados -> 'criancas', '[]'::jsonb)) loop
    if jsonb_typeof(k -> 'itens') <> 'array' then continue; end if;
    for i in select * from jsonb_array_elements(k -> 'itens') loop
      select p.preco into pr from privado.precos_formulario p where p.produto = i ->> 'produto';
      if pr is null then
        raise exception 'Produto desconhecido: %', i ->> 'produto' using errcode = '22023';
      end if;
      q := least(greatest(coalesce((i ->> 'qtd')::integer, 1), 1), 20);
      sub := sub + pr * q; qtd := qtd + q;
    end loop;
  end loop;
  if qtd = 0 then raise exception 'Escolha pelo menos um produto' using errcode = '22023'; end if;
  if now() < timestamptz '2027-01-01 00:00:00-03' then desc_ := round(sub * 0.10, 2); end if;
  return jsonb_build_object('subtotal', sub, 'desconto', desc_, 'total', sub - desc_, 'qtd', qtd);
end;
$$;

-- 2. Cobranças
create table public.cobrancas (
  id text primary key default encode(extensions.gen_random_bytes(18), 'hex'),
  tipo text not null check (tipo in ('solicitacao', 'pedido')),
  ref_id text not null,
  valor numeric(10, 2) not null check (valor > 0 and valor <= 20000),
  descricao text not null,
  nome text not null default '',
  email text not null default '',
  protocolo text not null default '',
  status text not null default 'pendente',
  mp jsonb not null default '{}'::jsonb,
  pagamentos jsonb not null default '[]'::jsonb,
  criado_em timestamptz not null default now(),
  criado_por uuid default auth.uid(),
  pago_em timestamptz
);
alter table public.cobrancas enable row level security;
create index cobrancas_ref on public.cobrancas (tipo, ref_id);
create policy "equipe le" on public.cobrancas for select to authenticated using ((select privado.eh_da_equipe()));
revoke all on public.cobrancas from anon;
revoke insert, update, delete, truncate, references, trigger on public.cobrancas from authenticated;

-- 3. Envio do formulário, agora devolvendo também o link de pagamento.
-- enviar_pedido (versão antiga) continua funcionando para quem estiver com a página antiga aberta.
create or replace function public.enviar_pedido_com_pagamento(dados jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  protocolo text; sol_id text; tot jsonb; cob text; ent text; descr text;
begin
  tot := privado.calcular_total(dados);
  protocolo := public.enviar_pedido(dados);
  select s.id into sol_id from public.solicitacoes s where s.data ->> 'protocolo' = protocolo order by s.criado_em desc limit 1;
  ent := coalesce(dados -> 'entrega' ->> 'tipo', 'retirada');
  descr := 'Papel & Magia, pedido ' || protocolo || case when ent = 'retirada' then '' else ' (produtos, sem o frete)' end;
  insert into public.cobrancas (tipo, ref_id, valor, descricao, nome, email, protocolo, criado_por)
  values ('solicitacao', sol_id, (tot ->> 'total')::numeric, descr,
          btrim(coalesce(dados ->> 'responsavel', '')), lower(btrim(coalesce(dados ->> 'email', ''))), protocolo, null)
  returning id into cob;
  update public.solicitacoes s
     set data = s.data || jsonb_build_object('cobranca', jsonb_build_object('id', cob, 'valor', tot -> 'total', 'subtotal', tot -> 'subtotal', 'desconto', tot -> 'desconto'))
   where s.id = sol_id;
  return jsonb_build_object('protocolo', protocolo, 'cobranca', cob, 'valor', tot -> 'total');
end;
$$;
revoke all on function public.enviar_pedido_com_pagamento(jsonb) from public;
grant execute on function public.enviar_pedido_com_pagamento(jsonb) to anon, authenticated;

-- 4. A equipe gera um link de pagamento para qualquer pedido (frete, pedido do WhatsApp ou do balcão)
create or replace function public.criar_cobranca(pedido_id text, valor numeric, descricao text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare p jsonb; cob text;
begin
  if not privado.eh_da_equipe() then raise exception 'Sem permissão' using errcode = '42501'; end if;
  select data into p from public.pedidos where id = pedido_id;
  if p is null then raise exception 'Pedido não encontrado' using errcode = 'P0002'; end if;
  if valor is null or valor <= 0 or valor > 20000 then raise exception 'Valor inválido' using errcode = '22023'; end if;
  insert into public.cobrancas (tipo, ref_id, valor, descricao, nome, protocolo)
  values ('pedido', pedido_id, round(valor, 2),
          left(coalesce(nullif(btrim(descricao), ''), 'Papel & Magia, pedido nº ' || coalesce(p ->> 'numero', '')), 200),
          coalesce(p ->> 'responsavel', ''), coalesce(p ->> 'numero', ''))
  returning id into cob;
  return cob;
end;
$$;
revoke all on function public.criar_cobranca(text, numeric, text) from public, anon;
grant execute on function public.criar_cobranca(text, numeric, text) to authenticated;

-- 5. Funções usadas só pela Edge Function (chave de serviço)
create or replace function public.mp_ler_cobranca(cob text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select to_jsonb(c) - 'criado_por' from public.cobrancas c where c.id = cob;
$$;

create or replace function public.mp_guardar(cob text, campos jsonb, email text default null)
returns void
language sql
security definer
set search_path = ''
as $$
  update public.cobrancas c
     set mp = c.mp || campos,
         email = coalesce(nullif(lower(btrim(mp_guardar.email)), ''), c.email)
   where c.id = cob;
$$;

-- Registra um pagamento confirmado pelo Mercado Pago (pode ser chamada várias vezes para o mesmo pagamento)
create or replace function public.mp_registrar(cob text, pag jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  c public.cobrancas; pid text; st text; v numeric; forma text; agora text; sol jsonb; ped_id text; ped jsonb; pago numeric; total numeric;
begin
  select * into c from public.cobrancas where id = cob for update;
  if c.id is null then return jsonb_build_object('ok', false, 'motivo', 'cobranca'); end if;
  pid := pag ->> 'id'; st := pag ->> 'status';
  -- guarda o último status de cada pagamento
  update public.cobrancas set pagamentos = (
    select coalesce(jsonb_agg(x), '[]'::jsonb) from jsonb_array_elements(pagamentos) x where x ->> 'id' <> pid
  ) || jsonb_build_array(pag) where id = cob;

  if st <> 'approved' or c.status = 'pago' then
    if c.status <> 'pago' and st in ('rejected', 'cancelled') then
      update public.cobrancas set status = 'pendente' where id = cob;
    end if;
    return jsonb_build_object('ok', true, 'status', case when c.status = 'pago' then 'pago' else st end);
  end if;

  v := round((pag ->> 'valor')::numeric, 2);
  forma := case when pag ->> 'tipo' in ('credit_card', 'debit_card', 'prepaid_card') then 'Cartão de crédito' else 'Pix' end;
  agora := to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"');
  update public.cobrancas set status = 'pago', pago_em = now() where id = cob;

  if c.tipo = 'solicitacao' then
    update public.solicitacoes s
       set data = s.data || jsonb_build_object('pagoOnline', jsonb_build_object('valor', v, 'forma', forma, 'em', agora, 'mpId', pid, 'cobranca', cob))
     where s.id = c.ref_id
    returning s.data into sol;
    ped_id := sol ->> 'pedidoId';  -- se a equipe já criou o pedido, ele também é atualizado
  else
    ped_id := c.ref_id;
  end if;

  if ped_id is not null then
    select data into ped from public.pedidos where id = ped_id for update;
    if ped is not null and not coalesce(ped -> 'pagamentosOnline', '[]'::jsonb) @> jsonb_build_array(jsonb_build_object('mpId', pid)) then
      pago := round(coalesce((ped ->> 'pago')::numeric, 0) + v, 2);
      -- total do pedido do mesmo jeito que o app calcula: produtos + frete - desconto
      select coalesce(sum(coalesce((i ->> 'qtd')::numeric, 0) * coalesce((i ->> 'preco')::numeric, 0)), 0) into total
        from jsonb_array_elements(case when jsonb_typeof(ped -> 'itens') = 'array' then ped -> 'itens' else '[]'::jsonb end) i;
      total := total + coalesce((ped -> 'entrega' ->> 'frete')::numeric, 0) - coalesce((ped ->> 'desconto')::numeric, 0);
      update public.pedidos set data = data || jsonb_build_object(
        'pago', pago,
        'formaPagamento', forma,
        'pagamentosOnline', coalesce(ped -> 'pagamentosOnline', '[]'::jsonb) || jsonb_build_array(jsonb_build_object('mpId', pid, 'valor', v, 'forma', forma, 'em', agora, 'cobranca', cob))
      ) || case when coalesce(ped ->> 'status', 'recebido') = 'recebido' and pago >= total - 0.009 and total > 0
                then jsonb_build_object('status', 'arte', 'pagoEm', coalesce(ped ->> 'pagoEm', agora))
                else '{}'::jsonb end
      where id = ped_id;
    end if;
  end if;
  return jsonb_build_object('ok', true, 'status', 'pago');
end;
$$;

revoke all on function public.mp_ler_cobranca(text) from public, anon, authenticated;
revoke all on function public.mp_guardar(text, jsonb, text) from public, anon, authenticated;
revoke all on function public.mp_registrar(text, jsonb) from public, anon, authenticated;
grant execute on function public.mp_ler_cobranca(text) to service_role;
grant execute on function public.mp_guardar(text, jsonb, text) to service_role;
grant execute on function public.mp_registrar(text, jsonb) to service_role;
