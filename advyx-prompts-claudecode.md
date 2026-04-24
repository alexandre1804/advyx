# Advyx — Prompts para Claude Code

---

## PROMPT 1 — SQL Supabase

```
Cria o SQL completo para o Supabase do projeto Advyx.

O Advyx é um sistema de triagem jurídica via WhatsApp.
Uma IA chamada Ana atende novos clientes de escritórios
de advocacia, faz a triagem do caso e cria um registro
automático no painel do advogado.

IMPORTANTE: cada advogado é um cliente independente.
Um advogado jamais pode ver, acessar ou modificar dados
de outro advogado. O isolamento deve ser total e garantido
pelo banco, não apenas pela aplicação.

---

Cria as seguintes tabelas:

**advogados**
- id (uuid, primary key, default gen_random_uuid())
- user_id (uuid, unique, FK auth.users) — vinculado ao auth do Supabase
- nome (text, not null)
- email (text, unique, not null)
- whatsapp (text) — número pessoal pra receber notificações
- numero_atendimento (text) — número do chip usado pela IA
- push_token (text) — token pra notificação PWA
- areas (text[]) — ex: ['trabalhista','civel','criminal']
- plano (text, default 'solo') — 'solo' ou 'escritorio'
- ativo (boolean, default true)
- created_at (timestamptz, default now())
- updated_at (timestamptz)

**conversas**
- id (uuid, primary key, default gen_random_uuid())
- advogado_id (uuid, not null, FK advogados.id ON DELETE CASCADE)
- telefone_cliente (text, not null)
- status (text, default 'ativa') — 'ativa' ou 'encerrada'
- created_at (timestamptz, default now())
- updated_at (timestamptz)

**mensagens**
- id (uuid, primary key, default gen_random_uuid())
- conversa_id (uuid, not null, FK conversas.id ON DELETE CASCADE)
- advogado_id (uuid, not null, FK advogados.id) — necessário para RLS direto
- remetente (text, not null) — 'cliente' ou 'agente'
- conteudo (text, not null)
- created_at (timestamptz, default now())

**casos**
- id (uuid, primary key, default gen_random_uuid())
- advogado_id (uuid, not null, FK advogados.id ON DELETE CASCADE)
- conversa_id (uuid, FK conversas.id)
- nome_cliente (text)
- telefone_cliente (text)
- area (text) — 'trabalhista', 'civel' ou 'criminal'
- problema (text)
- detalhes (text)
- tem_documentos (boolean, default false)
- urgencia (text, default 'media') — 'alta', 'media' ou 'baixa'
- resumo (text)
- status (text, default 'aberto') — 'aberto', 'concluido' ou 'parado'
- created_at (timestamptz, default now())
- updated_at (timestamptz)

**buffer_mensagens**
- id (uuid, primary key, default gen_random_uuid())
- advogado_id (uuid, not null)
- numero_remetente (text, not null)
- conteudo (text, not null)
- processado (boolean, default false)
- created_at (timestamptz, default now())

**erros_fluxo**
- id (uuid, primary key, default gen_random_uuid())
- advogado_id (uuid)
- numero_remetente (text)
- erro (text)
- created_at (timestamptz, default now())

---

Requisitos de segurança e RLS:

1. Habilita RLS em TODAS as tabelas

2. Para a tabela advogados:
   - SELECT, UPDATE, INSERT: auth.uid() = user_id
   - DELETE: bloqueado para todos

3. Para conversas, mensagens e casos:
   - Toda política usa:
     advogado_id = (SELECT id FROM advogados WHERE user_id = auth.uid())
   - SELECT, INSERT, UPDATE: apenas para o próprio advogado
   - DELETE: bloqueado para todos

4. buffer_mensagens e erros_fluxo:
   - Acessíveis apenas via service_role (n8n)
   - RLS habilitado, sem políticas de acesso para usuários autenticados

5. Função segura para o n8n (SECURITY DEFINER):
   - Cria função insert_caso(advogado_id, dados jsonb)
   - Valida que o advogado existe e está ativo antes de inserir
   - Garante que advogado_id não pode ser substituído pelo JSON da IA

6. Índices obrigatórios:
   - advogados: user_id, email, ativo, numero_atendimento
   - conversas: advogado_id, telefone_cliente, status
   - mensagens: conversa_id, advogado_id, created_at
   - casos: advogado_id, status, created_at, telefone_cliente
   - buffer_mensagens: advogado_id, numero_remetente, processado, created_at

7. Triggers:
   - updated_at automático em: advogados, conversas, casos
   - Ao inserir em casos: valida que advogado.ativo = true
   - Ao inserir em conversas: valida que advogado.ativo = true

8. Constraints CHECK:
   - conversas.status IN ('ativa', 'encerrada')
   - casos.status IN ('aberto', 'concluido', 'parado')
   - casos.urgencia IN ('alta', 'media', 'baixa')
   - casos.area IN ('trabalhista', 'civel', 'criminal')
   - mensagens.remetente IN ('cliente', 'agente')
   - advogados.plano IN ('solo', 'escritorio')

9. Extras:
   - COMMENT ON TABLE em todas as tabelas
   - COMMENT ON COLUMN nas colunas sensíveis
   - Todas as FK com ON DELETE CASCADE onde aplicável

Entrega tudo em um único bloco SQL pronto para rodar
no SQL Editor do Supabase sem nenhuma modificação.
```

---

## PROMPT 2 — Fluxo n8n (JSON)

```
Cria o arquivo JSON completo de um fluxo n8n para o projeto Advyx.

O Advyx é um sistema de triagem jurídica via WhatsApp.
Uma IA chamada Ana atende clientes de escritórios de advocacia,
faz a triagem do caso e cria um registro automático no painel.

Stack:
- Z-API para envio e recebimento de mensagens WhatsApp
- Supabase como banco de dados
- OpenAI GPT-4o como modelo de IA
- n8n hospedado em VPS própria

IMPORTANTE — SEGURANÇA E ISOLAMENTO DE DADOS:
Cada número de atendimento pertence a um único advogado.
O fluxo deve identificar o advogado_id pelo numero_atendimento
que recebeu a mensagem (campo da Z-API que indica qual instância
recebeu a mensagem). Um advogado jamais pode ver ou gravar dados
de outro. Nenhuma consulta ou inserção pode ocorrer sem o
advogado_id validado no início do fluxo.

---

Nós do fluxo em ordem:

1. **Webhook**
   - Recebe POST da Z-API a cada mensagem recebida
   - Extrai: numero_remetente, mensagem, timestamp, numero_atendimento
   - Ignora mensagens enviadas pelo próprio bot (fromMe: true)
   - Ignora mensagens de grupos (isGroup: true)
   - Retorna HTTP 200 imediatamente para não travar a Z-API

2. **Identifica advogado**
   - Consulta Supabase:
     SELECT id, ativo, whatsapp, push_token
     FROM advogados
     WHERE numero_atendimento = '{{ numero_atendimento }}'
   - Se não encontrar: encerra o fluxo silenciosamente
   - Se advogado.ativo = false: encerra sem resposta
   - Se encontrar: salva advogado_id no contexto e segue
   - Este nó é o portão de segurança — sem advogado_id validado,
     nenhum nó seguinte executa

3. **Buffer de mensagens**
   - INSERT em buffer_mensagens:
     (advogado_id, numero_remetente, conteudo, created_at)
   - Nó Wait: aguarda 4 segundos
   - Verifica lock: consulta se já existe processamento ativo
     para o mesmo numero_remetente + advogado_id
     (campo processado = true nos últimos 6 segundos)
   - Se lock ativo: encerra sem processar (evita duplicata)
   - Se sem lock: marca processado = true e continua
   - Consulta buffer: busca todas as mensagens do mesmo
     numero_remetente + advogado_id com processado = true
     nos últimos 6 segundos
   - Agrupa conteúdos em uma única string separada por \n

4. **Busca ou cria conversa ativa**
   - Consulta Supabase — SEMPRE com filtro duplo:
     WHERE status = 'ativa'
     AND telefone_cliente = '{{ numero_remetente }}'
     AND advogado_id = '{{ advogado_id }}'
   - Se existe: retorna conversa_id e carrega últimas 20 mensagens
     ordenadas por created_at ASC
   - Se não existe: INSERT em conversas com advogado_id obrigatório,
     retorna novo conversa_id com histórico vazio
   - Nunca consultar ou criar conversa sem advogado_id

5. **AI Agent**
   - Modelo: gpt-4o
   - System prompt: prompt completo da Ana (triagem jurídica)
   - Input: histórico formatado como array de mensagens
     + mensagem agrupada do cliente
   - Output esperado:
     — Texto normal da Ana para o cliente
     — Quando triagem concluída: JSON delimitado por
       <CASO_JSON> e </CASO_JSON> ao final da resposta
   - Timeout: 30 segundos
   - Se timeout: responde ao cliente com mensagem padrão de erro

6. **Salva mensagens**
   - INSERT em mensagens (remetente='cliente'):
     conversa_id, advogado_id, conteudo = mensagem_agrupada
   - INSERT em mensagens (remetente='agente'):
     conversa_id, advogado_id, conteudo = resposta_ana completa
   - UPDATE em conversas: updated_at = now()
   - advogado_id sempre vindo do contexto do fluxo, nunca de input externo

7. **Condição: triagem concluída?**
   - Verifica se a resposta contém a tag <CASO_JSON>
   - Se não: vai direto pro Nó 8
   - Se sim: extrai JSON entre as tags, valida estrutura e segue
     pro Nó 8 e depois Nó 9

8. **Envia resposta ao cliente (Z-API)**
   - HTTP Request POST
   - URL: {{ $env.ZAPI_URL }}/send-text
   - Header: Authorization Bearer {{ $env.ZAPI_TOKEN }}
   - Body: { phone: numero_remetente, message: resposta_limpa }
   - resposta_limpa = texto da Ana com <CASO_JSON>...</CASO_JSON> removido
   - Retry: 2 tentativas com intervalo de 2s em caso de falha

9. **Cria caso no Supabase** (só se triagem concluída)
   - Valida estrutura do JSON extraído (campos obrigatórios presentes)
   - Chama a função SQL segura insert_caso() do Supabase
   - advogado_id e conversa_id sempre vindos do contexto do fluxo,
     NUNCA do JSON gerado pela IA (prevenção de injeção)
   - Campos do JSON usados: nome_cliente, telefone_cliente, area,
     problema, detalhes, tem_documentos, urgencia, resumo
   - UPDATE em conversas: status = 'encerrada'

10. **Notifica advogado — dois ramos em paralelo** (só se triagem concluída)
    - Ramo A — WhatsApp pessoal:
      HTTP Request Z-API para o whatsapp do advogado
      (vindo do Nó 2, nunca de input externo)
      Mensagem: "📋 Novo caso: [nome_cliente] · [area]
      Acesse seu painel Advyx."
    - Ramo B — Push notification:
      HTTP Request POST para {{ $env.PWA_API_URL }}/notify
      Body: { advogado_id, titulo: "Novo caso",
              corpo: nome_cliente + " · " + area,
              push_token: token do advogado (vindo do Nó 2) }

11. **Tratamento de erros global**
    - Nó Error Trigger conectado a todos os nós críticos
    - INSERT em erros_fluxo: advogado_id, numero_remetente, erro, created_at
    - Tenta enviar mensagem padrão ao cliente via Z-API:
      "Desculpe, tive um problema técnico. Tente novamente em instantes."
    - Se o erro for no Nó 2 (advogado não encontrado): não responde nada

---

Variáveis de ambiente obrigatórias:
- ZAPI_URL — URL base da instância Z-API
- ZAPI_TOKEN — token de autenticação Z-API
- SUPABASE_URL — URL do projeto Supabase
- SUPABASE_SERVICE_KEY — chave service_role (nunca a anon key)
- OPENAI_API_KEY — chave da OpenAI
- PWA_API_URL — URL da API da PWA para push notifications

Requisitos do JSON final:
- Compatível com n8n versão 1.x
- Nó HTTP Request para chamadas Z-API
- Nó Supabase nativo do n8n onde possível
- Todas as variáveis sensíveis usando {{ $env.NOME }}
- Sticky notes explicando cada seção do fluxo
- Retornar JSON completo pronto para importar
  no n8n via Menu > Import Workflow
```
