# Documentação Técnica — Automação de Upload de Laudos

> **Versão pública / sanitizada**
>
> Esta documentação descreve a arquitetura e as decisões técnicas em nível conceitual. Identificadores de empresa, servidores, contas, endereços de rede, caminhos internos, endpoints, nomes de arquivos operacionais e detalhes de configuração foram removidos ou generalizados.
>
> **Observação:** este documento não substitui a documentação operacional privada nem contém parâmetros suficientes para acessar ou administrar o ambiente real.

## 1. Visão Geral

Automação do processo de upload de laudos (Certificados de Análise) no site institucional. O fluxo reduz etapas manuais: geração do PDF no sistema ERP, salvamento em uma pasta compartilhada e envio do arquivo com seus metadados ao site.

### Arquitetura geral

```text
ERP (relatório PDF) → Pasta compartilhada → Monitor de arquivos → n8n (Docker/Linux) → Site institucional
```

## 2. Infraestrutura — visão geral

- Servidor Linux interno, com acesso restrito à equipe autorizada.
- n8n self-hosted executado em container Docker.
- Imagem customizada do n8n com ambiente Python e biblioteca de extração de PDF.
- Scripts auxiliares montados no container com permissão somente de leitura quando possível.
- Pasta compartilhada disponibilizada ao container por montagem de volume.
- A interface administrativa deve ser acessada por canal seguro e autenticado.
- Endereços, portas, nomes de host, usuários, caminhos reais, variáveis de ambiente e configuração detalhada ficam exclusivamente na documentação interna.

## 3. Detecção de novos arquivos — pasta compartilhada

Uma origem dos arquivos é uma pasta compartilhada em servidor de arquivos. O sistema utiliza **polling**: verifica periodicamente o conteúdo da pasta e compara os arquivos encontrados com um registro local de itens já processados.

### Comportamento do monitor

- Executa verificações periódicas.
- Mantém um controle de arquivos processados para evitar reenvios desnecessários.
- Detecta alterações relevantes no ponto de montagem da pasta compartilhada.
- Quando identifica uma mudança no estado da montagem, reinicializa o serviço de processamento para atualizar a visão do volume.

### Persistência do monitor

O monitor é executado como serviço do sistema, com reinício automático em caso de falha. Os comandos de instalação, nomes de serviços, usuários e caminhos reais foram omitidos por segurança e devem permanecer na documentação privada.

## 4. Fluxo de detecção

| Aspecto | Descrição |
|---|---|
| Pasta monitorada | Compartilhamento interno de documentos |
| Mecanismo | Polling periódico |
| Controle de duplicidade | Registro local de arquivos processados |
| Serviço | Serviço do sistema com reinício automático |
| Destino | Workflow de processamento no n8n |
| Motivo da escolha | Notificações de sistema de arquivos podem ser pouco confiáveis em alguns compartilhamentos de rede |

## 5. Pipeline n8n — pós-detecção

A partir da detecção do arquivo, o fluxo realiza as seguintes etapas:

1. O webhook interno recebe os metadados necessários para localizar o arquivo. O endereço e identificador reais do webhook não são publicados.
2. Um nó de código lê o PDF e prepara o conteúdo binário para os nós seguintes.
3. Um nó de código executa o script de extração, com limite de tempo configurado.
4. O script Python extrai campos do documento, como código do produto, descrição, lote, datas e conclusão, utilizando `pdfplumber`.
5. O pipeline trata erros conhecidos, incluindo falhas e timeout de extração.
6. Uma requisição HTTP envia o arquivo e os metadados ao endpoint de upload do site.
7. A autenticação é feita por token mantido em configuração privada, fora do controle de versão.
8. O workflow trata falhas HTTP e duplicidades, encaminhando notificações quando necessário.
9. Quando o produto não é localizado no cadastro, o fluxo envia um alerta para revisão humana.

## 6. Endpoint no site institucional

O site recebe o arquivo e seus metadados por uma rota de API protegida por autenticação.

### Comportamento geral

- Valida a credencial de integração.
- Verifica duplicidade antes de persistir o arquivo.
- Tenta relacionar o código extraído ao cadastro de produtos.
- Armazena o documento com nome de arquivo gerado pelo sistema.
- Registra os metadados no banco de dados.
- Retorna uma resposta estruturada indicando sucesso, duplicidade e situação do vínculo com o produto.

> Os nomes reais de controllers, rotas, arquivos de configuração, tabelas, colunas, tokens, parâmetros de autenticação e detalhes de banco foram omitidos. Esses dados devem ser compartilhados apenas em documentação interna com acesso restrito.

### 6.1. Tratamento de produto não encontrado

Quando o código extraído não corresponde a um produto cadastrado, o sistema permite registrar o laudo sem vínculo imediato com o produto. A resposta sinaliza que o relacionamento não foi resolvido, e o workflow dispara uma notificação para revisão humana.

Essa abordagem evita rejeitar documentos válidos por inconsistências ou atrasos no cadastro, mantendo a necessidade de validação posterior.

## 7. Incidente técnico — montagem de compartilhamento de rede desatualizada

### 7.1. Sintoma

Arquivos novos apareciam no compartilhamento de rede, mas não eram acessíveis pelo container de processamento. O serviço de monitoramento permanecia ativo, enquanto as execuções falhavam ao tentar abrir os arquivos.

### 7.2. Causa raiz

A montagem de volume do container utilizava propagação privada de mounts. Após a queda e remontagem do compartilhamento no host, a alteração não era propagada para o container. O processo continuava enxergando uma referência desatualizada ao ponto de montagem, embora os arquivos estivessem disponíveis no host.

### 7.3. Correção operacional

A reinicialização do container atualizava a montagem e restaurava o acesso aos arquivos. Documentação pública não inclui comandos operacionais específicos nem nomes de recursos reais.

### 7.4. Correção permanente

O monitor foi ajustado para verificar periodicamente o identificador da montagem do compartilhamento. Quando detecta alteração, reinicializa o container e atualiza o registro de estado.

### 7.5. Validação e recuperação

O comportamento foi validado em ambiente controlado, simulando uma alteração no identificador da montagem e verificando a recuperação automática. Scripts de reprocessamento e logs operacionais foram omitidos desta versão pública.

## 8. Segurança e publicação

- Não incluir credenciais, tokens, cookies, chaves privadas ou arquivos `.env`.
- Não publicar IPs internos, hostnames, nomes de usuários, URLs privadas, UUIDs de webhook ou caminhos reais.
- Não publicar logs contendo nomes de arquivos, dados de clientes, fornecedores, colaboradores ou documentos.
- Manter scripts de produção, backups, comandos administrativos e configurações completas em repositório privado.
- Usar variáveis de ambiente ou um gerenciador de segredos para credenciais.
- Aplicar HTTPS e autenticação adequada às interfaces e integrações.
- Revisar o histórico Git antes de tornar o repositório público; remover dados sensíveis de commits antigos também é necessário.
- Tratar esta versão como documentação técnica de portfólio, não como manual de implantação.
