-- ============================================================
-- ADVYX — SQL Completo para Supabase
-- Sistema de triagem jurídica via WhatsApp (IA: Ana)
-- ============================================================

-- ============================================================
-- FUNÇÃO AUXILIAR: atualiza updated_at automaticamente
-- ============================================================

CREATE OR REPLACE FUNCTION set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$;

-- ============================================================
-- TABELA: advogados
-- ============================================================

COMMENT ON TABLE advogados IS 'Clientes do Advyx — cada advogado é um tenant isolado';

CREATE TABLE IF NOT EXISTS advogados (
  id                  UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id             UUID        UNIQUE NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  nome                TEXT        NOT NULL,
  email               TEXT        UNIQUE NOT NULL,
  whatsapp            TEXT,
  numero_atendimento  TEXT,
  push_token          TEXT,
  areas               TEXT[],
  plano               TEXT        NOT NULL DEFAULT 'solo'
                                  CHECK (plano IN ('solo', 'escritorio')),
  ativo               BOOLEAN     NOT NULL DEFAULT true,
  created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at          TIMESTAMPTZ
);

COMMENT ON COLUMN advogados.user_id             IS 'Vínculo com auth.users do Supabase';
COMMENT ON COLUMN advogados.numero_atendimento  IS 'Número do chip usado pela IA Ana (Z-API)';
COMMENT ON COLUMN advogados.push_token          IS 'Token para notificação PWA';
COMMENT ON COLUMN advogados.areas               IS 'Áreas de atuação: trabalhista, civel, criminal';
COMMENT ON COLUMN advogados.plano               IS 'Plano contratado: solo ou escritorio';

CREATE INDEX IF NOT EXISTS idx_advogados_user_id            ON advogados (user_id);
CREATE INDEX IF NOT EXISTS idx_advogados_email              ON advogados (email);
CREATE INDEX IF NOT EXISTS idx_advogados_ativo              ON advogados (ativo);
CREATE INDEX IF NOT EXISTS idx_advogados_numero_atendimento ON advogados (numero_atendimento);

CREATE TRIGGER trg_advogados_updated_at
  BEFORE UPDATE ON advogados
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- ============================================================
-- TABELA: conversas
-- ============================================================

COMMENT ON TABLE conversas IS 'Sessões de atendimento entre a Ana e os clientes';

CREATE TABLE IF NOT EXISTS conversas (
  id                UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  advogado_id       UUID        NOT NULL REFERENCES advogados(id) ON DELETE CASCADE,
  telefone_cliente  TEXT        NOT NULL,
  status            TEXT        NOT NULL DEFAULT 'ativa'
                                CHECK (status IN ('ativa', 'encerrada')),
  created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at        TIMESTAMPTZ
);

COMMENT ON COLUMN conversas.advogado_id      IS 'Isolamento de tenant: dono da conversa';
COMMENT ON COLUMN conversas.telefone_cliente IS 'Número WhatsApp do cliente atendido';

CREATE INDEX IF NOT EXISTS idx_conversas_advogado_id      ON conversas (advogado_id);
CREATE INDEX IF NOT EXISTS idx_conversas_telefone_cliente ON conversas (telefone_cliente);
CREATE INDEX IF NOT EXISTS idx_conversas_status           ON conversas (status);

CREATE TRIGGER trg_conversas_updated_at
  BEFORE UPDATE ON conversas
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Valida advogado ativo ao criar conversa
CREATE OR REPLACE FUNCTION check_advogado_ativo_conversa()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  IF NOT (SELECT ativo FROM advogados WHERE id = NEW.advogado_id) THEN
    RAISE EXCEPTION 'Advogado inativo. Não é possível criar conversa.';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_conversas_advogado_ativo
  BEFORE INSERT ON conversas
  FOR EACH ROW EXECUTE FUNCTION check_advogado_ativo_conversa();

-- ============================================================
-- TABELA: mensagens
-- ============================================================

COMMENT ON TABLE mensagens IS 'Mensagens trocadas em cada conversa';

CREATE TABLE IF NOT EXISTS mensagens (
  id          UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  conversa_id UUID        NOT NULL REFERENCES conversas(id) ON DELETE CASCADE,
  advogado_id UUID        NOT NULL REFERENCES advogados(id),
  remetente   TEXT        NOT NULL CHECK (remetente IN ('cliente', 'agente')),
  conteudo    TEXT        NOT NULL,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

COMMENT ON COLUMN mensagens.advogado_id IS 'Denormalizado para RLS direto sem JOIN';
COMMENT ON COLUMN mensagens.remetente   IS 'Quem enviou: cliente ou agente (Ana)';
COMMENT ON COLUMN mensagens.conteudo    IS 'Conteúdo da mensagem';

CREATE INDEX IF NOT EXISTS idx_mensagens_conversa_id ON mensagens (conversa_id);
CREATE INDEX IF NOT EXISTS idx_mensagens_advogado_id ON mensagens (advogado_id);
CREATE INDEX IF NOT EXISTS idx_mensagens_created_at  ON mensagens (created_at);

-- ============================================================
-- TABELA: casos
-- ============================================================

COMMENT ON TABLE casos IS 'Registros de triagem concluída pela Ana';

CREATE TABLE IF NOT EXISTS casos (
  id               UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  advogado_id      UUID        NOT NULL REFERENCES advogados(id) ON DELETE CASCADE,
  conversa_id      UUID        REFERENCES conversas(id),
  nome_cliente     TEXT,
  telefone_cliente TEXT,
  area             TEXT        CHECK (area IN ('trabalhista', 'civel', 'criminal')),
  problema         TEXT,
  detalhes         TEXT,
  tem_documentos   BOOLEAN     NOT NULL DEFAULT false,
  urgencia         TEXT        NOT NULL DEFAULT 'media'
                               CHECK (urgencia IN ('alta', 'media', 'baixa')),
  resumo           TEXT,
  status           TEXT        NOT NULL DEFAULT 'aberto'
                               CHECK (status IN ('aberto', 'concluido', 'parado')),
  created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at       TIMESTAMPTZ
);

COMMENT ON COLUMN casos.advogado_id  IS 'Isolamento de tenant: dono do caso';
COMMENT ON COLUMN casos.area         IS 'Área jurídica: trabalhista, civel ou criminal';
COMMENT ON COLUMN casos.urgencia     IS 'Nível de urgência avaliado pela Ana';
COMMENT ON COLUMN casos.resumo       IS 'Resumo gerado pela IA ao final da triagem';

CREATE INDEX IF NOT EXISTS idx_casos_advogado_id      ON casos (advogado_id);
CREATE INDEX IF NOT EXISTS idx_casos_status           ON casos (status);
CREATE INDEX IF NOT EXISTS idx_casos_created_at       ON casos (created_at);
CREATE INDEX IF NOT EXISTS idx_casos_telefone_cliente ON casos (telefone_cliente);

CREATE TRIGGER trg_casos_updated_at
  BEFORE UPDATE ON casos
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Valida advogado ativo ao criar caso
CREATE OR REPLACE FUNCTION check_advogado_ativo_caso()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  IF NOT (SELECT ativo FROM advogados WHERE id = NEW.advogado_id) THEN
    RAISE EXCEPTION 'Advogado inativo. Não é possível criar caso.';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_casos_advogado_ativo
  BEFORE INSERT ON casos
  FOR EACH ROW EXECUTE FUNCTION check_advogado_ativo_caso();

-- ============================================================
-- TABELA: buffer_mensagens
-- ============================================================

COMMENT ON TABLE buffer_mensagens IS 'Buffer temporário para agrupamento de mensagens do n8n';

CREATE TABLE IF NOT EXISTS buffer_mensagens (
  id               UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  advogado_id      UUID        NOT NULL,
  numero_remetente TEXT        NOT NULL,
  conteudo         TEXT        NOT NULL,
  processado       BOOLEAN     NOT NULL DEFAULT false,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT now()
);

COMMENT ON COLUMN buffer_mensagens.advogado_id      IS 'Tenant dono do buffer — acesso apenas via service_role';
COMMENT ON COLUMN buffer_mensagens.processado       IS 'Flag de lock para evitar processamento duplicado';

CREATE INDEX IF NOT EXISTS idx_buffer_advogado_id      ON buffer_mensagens (advogado_id);
CREATE INDEX IF NOT EXISTS idx_buffer_numero_remetente ON buffer_mensagens (numero_remetente);
CREATE INDEX IF NOT EXISTS idx_buffer_processado       ON buffer_mensagens (processado);
CREATE INDEX IF NOT EXISTS idx_buffer_created_at       ON buffer_mensagens (created_at);

-- ============================================================
-- TABELA: erros_fluxo
-- ============================================================

COMMENT ON TABLE erros_fluxo IS 'Log de erros capturados pelo fluxo n8n';

CREATE TABLE IF NOT EXISTS erros_fluxo (
  id               UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  advogado_id      UUID,
  numero_remetente TEXT,
  erro             TEXT,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT now()
);

COMMENT ON COLUMN erros_fluxo.advogado_id      IS 'Tenant relacionado ao erro (pode ser nulo se não identificado)';
COMMENT ON COLUMN erros_fluxo.erro             IS 'Mensagem ou stack trace do erro';

-- ============================================================
-- RLS — HABILITA EM TODAS AS TABELAS
-- ============================================================

ALTER TABLE advogados       ENABLE ROW LEVEL SECURITY;
ALTER TABLE conversas       ENABLE ROW LEVEL SECURITY;
ALTER TABLE mensagens       ENABLE ROW LEVEL SECURITY;
ALTER TABLE casos           ENABLE ROW LEVEL SECURITY;
ALTER TABLE buffer_mensagens ENABLE ROW LEVEL SECURITY;
ALTER TABLE erros_fluxo     ENABLE ROW LEVEL SECURITY;

-- ============================================================
-- RLS POLICIES — advogados
-- ============================================================

CREATE POLICY advogados_select ON advogados
  FOR SELECT
  USING (auth.uid() = user_id);

CREATE POLICY advogados_insert ON advogados
  FOR INSERT
  WITH CHECK (auth.uid() = user_id);

CREATE POLICY advogados_update ON advogados
  FOR UPDATE
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- DELETE bloqueado para todos (sem policy = nenhum acesso)

-- ============================================================
-- RLS POLICIES — conversas
-- ============================================================

CREATE POLICY conversas_select ON conversas
  FOR SELECT
  USING (
    advogado_id = (SELECT id FROM advogados WHERE user_id = auth.uid())
  );

CREATE POLICY conversas_insert ON conversas
  FOR INSERT
  WITH CHECK (
    advogado_id = (SELECT id FROM advogados WHERE user_id = auth.uid())
  );

CREATE POLICY conversas_update ON conversas
  FOR UPDATE
  USING (
    advogado_id = (SELECT id FROM advogados WHERE user_id = auth.uid())
  )
  WITH CHECK (
    advogado_id = (SELECT id FROM advogados WHERE user_id = auth.uid())
  );

-- DELETE bloqueado para todos

-- ============================================================
-- RLS POLICIES — mensagens
-- ============================================================

CREATE POLICY mensagens_select ON mensagens
  FOR SELECT
  USING (
    advogado_id = (SELECT id FROM advogados WHERE user_id = auth.uid())
  );

CREATE POLICY mensagens_insert ON mensagens
  FOR INSERT
  WITH CHECK (
    advogado_id = (SELECT id FROM advogados WHERE user_id = auth.uid())
  );

CREATE POLICY mensagens_update ON mensagens
  FOR UPDATE
  USING (
    advogado_id = (SELECT id FROM advogados WHERE user_id = auth.uid())
  )
  WITH CHECK (
    advogado_id = (SELECT id FROM advogados WHERE user_id = auth.uid())
  );

-- DELETE bloqueado para todos

-- ============================================================
-- RLS POLICIES — casos
-- ============================================================

CREATE POLICY casos_select ON casos
  FOR SELECT
  USING (
    advogado_id = (SELECT id FROM advogados WHERE user_id = auth.uid())
  );

CREATE POLICY casos_insert ON casos
  FOR INSERT
  WITH CHECK (
    advogado_id = (SELECT id FROM advogados WHERE user_id = auth.uid())
  );

CREATE POLICY casos_update ON casos
  FOR UPDATE
  USING (
    advogado_id = (SELECT id FROM advogados WHERE user_id = auth.uid())
  )
  WITH CHECK (
    advogado_id = (SELECT id FROM advogados WHERE user_id = auth.uid())
  );

-- DELETE bloqueado para todos

-- ============================================================
-- RLS — buffer_mensagens e erros_fluxo
-- Acessíveis apenas via service_role (n8n)
-- RLS habilitado sem policies para usuários autenticados
-- ============================================================

-- Nenhuma policy criada — acesso bloqueado para auth users.
-- O n8n usa SUPABASE_SERVICE_KEY (service_role) que bypassa RLS.

-- ============================================================
-- FUNÇÃO SEGURA: insert_caso (SECURITY DEFINER para n8n)
-- ============================================================

CREATE OR REPLACE FUNCTION insert_caso(
  p_advogado_id UUID,
  p_conversa_id UUID,
  p_dados       JSONB
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_ativo  BOOLEAN;
  v_caso_id UUID;
BEGIN
  -- Valida que o advogado existe e está ativo
  SELECT ativo INTO v_ativo
  FROM advogados
  WHERE id = p_advogado_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Advogado não encontrado: %', p_advogado_id;
  END IF;

  IF NOT v_ativo THEN
    RAISE EXCEPTION 'Advogado inativo. Inserção de caso bloqueada.';
  END IF;

  -- advogado_id e conversa_id vêm do contexto do fluxo (parâmetros),
  -- nunca do JSON gerado pela IA, prevenindo injeção de tenant.
  INSERT INTO casos (
    advogado_id,
    conversa_id,
    nome_cliente,
    telefone_cliente,
    area,
    problema,
    detalhes,
    tem_documentos,
    urgencia,
    resumo
  )
  VALUES (
    p_advogado_id,
    p_conversa_id,
    p_dados->>'nome_cliente',
    p_dados->>'telefone_cliente',
    p_dados->>'area',
    p_dados->>'problema',
    p_dados->>'detalhes',
    COALESCE((p_dados->>'tem_documentos')::BOOLEAN, false),
    COALESCE(p_dados->>'urgencia', 'media'),
    p_dados->>'resumo'
  )
  RETURNING id INTO v_caso_id;

  RETURN v_caso_id;
END;
$$;

COMMENT ON FUNCTION insert_caso IS
  'Inserção segura de caso via n8n. advogado_id é sempre validado por parâmetro, nunca pelo JSON da IA.';

-- ============================================================
-- FIM DO SCRIPT
-- ============================================================
