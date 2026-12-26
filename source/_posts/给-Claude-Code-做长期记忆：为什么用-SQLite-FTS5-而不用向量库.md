---
title: 给 Claude Code 做长期记忆：为什么用 SQLite FTS5 而不用向量库
tags:
  - Claude
  - SQLite
  - MCP
  - AI
categories:
  - 技术
abbrlink: 12726
date: 2026-12-26 22:48:46
---

每次开一个新的 Claude Code 会话，我都要把上个月踩过的坑重新讲一遍：HK 那台机器哪条证书通道归哪个程序管、`fail2ban` 在这台机器上为什么装了不封、某个仓库的 DEV 分支被哪个 worktree 占着、本地没有 MSVC 所以 `cargo check` 是假希望。讲一遍两遍还行，讲十遍就烦了。

最先试的是 `CLAUDE.md`。能塞，但它在每个会话里无条件进上下文，越写越长，最后变成一个每轮都在付费的巨型备忘录，而且大部分内容跟当前任务无关。后来又用了一套基于 Markdown 文件的记忆目录，靠一个 `MEMORY.md` 索引来检索。问题是索引本身要人维护，条目一多，模型还是只记得索引里提到的那几条，真正想找的东西不一定翻得到。

我想要的东西其实不复杂：**本地一个文件，跨会话可用，能按关键词精确找回来，不依赖任何外部服务**。于是写了一个很小的 MCP Server —— `sqlite-memory`，一个单文件 SQLite 库，Claude Code 和 VS Code 里的 Copilot 共用。

## 为什么没有上向量库

这个决定几乎没怎么纠结。

记忆库里的内容不是文章、不是知识库，而是**短小、离散、强事实性的条目**：某个路径、某条命令、某个已经确认的结论、某个只在特定版本出现的坑。我的查询方式也很固定——“上次那个 fail2ban 的坑”“hk 上 PocketBase 的证书在哪查”“Windows Terminal 哪个进程名”。这种需求要的是精确命中，不是语义相似。

向量检索的毛病恰好在这里：它总能把“看起来相关”的东西找回来。你问 A 机器的端口占用，它可能把 B 机器上“端口被占用时怎么排查”的泛泛建议推给你。对聊天机器人来说这是加分项，对运维记忆来说这是干扰项，甚至比没查到更危险——模型会把一条来源不同、条件不同的旧结论当成当前事实用。

再往下算成本：

- 要向量就得有 embedding 模型。本地方案意味着再维护一个模型进程或本地推理库，这套记忆系统的初衷是 `stdio` 启动、一个 `.db` 文件拷走就能用，加一个模型进来就不是一回事了；
- embedding 模型的版本一变，全库要重新算一遍向量；换一个 provider，索引直接作废；
- 现在数据本身就在 SQLite 里，再加一份向量索引等于同时维护两套存储、两套排序、两套一致性逻辑。

更重要的是，中文场景里真正麻烦的根本不是“语义”，而是**分词**。FTS5 自带的 `unicode61` 分词器对中文基本等于没有分词，整段中文会被当成一个 token。换成 `trigram` 之后才算能用：把文本切成连续三字符片段建索引，中文不需要先切词就能按子串命中。这个方案朴素、可解释、出了问题能直接打开数据库看索引，比一个黑盒相似度分数好调试得多。

当然，FTS5 也不是没有代价，后面单独说。

## 数据模型：只增不删，版本可回溯

整个服务只有四张表里的三张：`memories`、`memory_events`、`memories_fts`。设计目标很简单：**同一主题只有一条有效记录，内容变了留旧版本，任何时候都能查到是谁、因为什么改的**。

### 主表与唯一约束

`memories` 里几个关键字段：

```text
scope        作用域：global / 或具体项目名
category     preference / decision / fact / pitfall
memory_key   同一 scope 内的稳定标识
topic        标题
content      正文
importance   1~5，排序用
status       active / superseded / archived
replaces_id  指向被它取代的上一条
```

防止同一主题写出多条 active 的，不是应用层判断，而是一个 SQLite 的局部唯一索引：

```sql
CREATE UNIQUE INDEX idx_memories_active_key
  ON memories(scope, memory_key)
  WHERE status = 'active';
```

`upsert_memory` 的逻辑就是围绕这个索引转的：

1. 查 `scope + memory_key` 的 active 记录；
2. 没有就插入，`status = active`；
3. 有且 `topic / content / importance` 全一致，直接返回“未改动”，不污染历史；
4. 有但内容变了：先把旧记录置为 `superseded`，让出唯一索引槽位，再插新记录，`replaces_id` 指回旧 id，同时在 `memory_events` 写一条 `supersede` 流水。

没有物理删除，只有一个 `archive_memory` 做软删除。理由很实际：一条被判定过时的记忆，过半年可能又变成有用的线索；哪怕真没用，它也不占多少空间。历史完整保留，才敢让模型自动写。

### FTS5 外部内容表

全文索引单独建虚拟表，`content='memories'` 用外部内容表模式，不额外存一份正文：

```sql
CREATE VIRTUAL TABLE memories_fts USING fts5(
  topic,
  content,
  tags,
  memory_key,
  content='memories',
  content_rowid='id',
  tokenize='trigram'
);
```

再配三个 `AFTER INSERT / UPDATE / DELETE` 触发器同步，应用层不用记得手动维护索引。

## 检索：为什么必须处理两字中文

`trigram` 有个硬限制：**每个检索词至少三个字符**。英文 `PowerShell`、`FFmpeg`、`fail2ban` 没问题；中文两字词——`部署`、`端口`、`证书`——直接进 FTS5 是查不到的。

第一版就踩在这里。明明库里有一条“端口占用”，搜 `端口` 返回 0，以为是数据没写进去，开 `SQLITE_MEMORY_DEBUG=1` 看 SQL 才发现 FTS 压根没匹配上。

最终的做法是按词长分流：

- 查询按空白切词、去重；
- **长度 ≥ 3 的词**拼成 FTS5 短语，多个短语用 `AND` 连接；
- **长度 < 3 的词**单独拿出来，叠加 `LIKE '%词%'` 的交集过滤；
- 如果 FTS 一条都没命中（比如长词没出现），或者全部词都短于 3 个字符，整条查询回退到全词 `LIKE` 交集。

SQL 大致长这样：

```sql
SELECT m.*, bm25(memories_fts) AS rank
FROM memories m
JOIN memories_fts ON memories_fts.rowid = m.id
WHERE memories_fts MATCH ?
  AND m.status = 'active'
  AND m.content LIKE ? ESCAPE '\'   -- 短词补充过滤
ORDER BY m.importance DESC, rank, m.id DESC
LIMIT ?;
```

几个细节都不是拍脑袋加的：

- **用户输入里的 `*` `-` `(` `)` `OR` 必须转义**。FTS5 的 MATCH 语法会把它们当操作符，包成带引号的短语并转义内部双引号，免得普通搜索词把查询搞成语法错误；`LIKE` 路径同样对 `%`、`_`、`\` 做转义。
- **排序是 `importance DESC` 优先于 bm25 分数**。记忆不是网页，一条 importance=5 的环境结论不应该被一条命中了更多次关键词的琐碎记录压下去。
- **命中统计不刷新 `updated_at`**。`search_memory` 会累加 `hit_count`、记 `last_hit_at`，但不碰 `updated_at`——否则每次检索都把老记忆顶到“最近记忆”列表最前面，`list_recent_memories` 就直接废了。
- **用 `LIMIT (limit + 1)` 判断是否还有更多**，`truncated` 才可靠；搜索命中的 `hit_count` 返回的是自增后的值，被截断掉的那几条不算本次命中。

这里的语义是纯 `AND`：词越多结果越少。所以检索记忆的时候，“拆成两三个关键词”比“一整句自然语言”有效得多；写一整个带虚词的句子，只会把结果全部筛没。

## 写什么比怎么检索更重要

工具上线之后最大的问题不是技术，而是**写进去的东西会过期**。

记忆库没有 TTL，也没有衰减机制。排序看 importance 和命中，不看你是什么时候写的。一句“服务现在跑在 VPS 上”如果半年后还躺在库里，它被检索到的时候就是一条错误答案，而且模型会很自信地引用它。这比没有记忆更糟。

后来定了一条写入纪律，也写进了给 Claude 读的规则里：

- **稳定信息写具体值**：路径、别名、架构结论、踩坑判据、环境约定。这类内容写死没问题。
- **易变状态写“去哪查、怎么查”**，必要时才附 `YYYY-MM-DD 实测` 快照和现查命令。磁盘余量、内存、端口占用、服务在跑与否，不该以值的形式进库。
- **不是每轮对话都写**。只有用户明确表达的长期偏好、确认的环境事实、定下的技术决策、踩到并找到规避方法的坑，才值得落一条；临时输出、大段源码、一次性过程、未验证猜测一概不写。
- 每条正文压到两百字以内，先结论后理由；同一主题先搜再复用 `memory_key`，让旧版本自然变成 superseded，不另造近义 key。

这样库里的条目数量不会爆炸，重要性排序也才有意义。

## 几个工程上的小决定

- **纯 `stdio` MCP Server，日志只能走 `stderr`**。`stdout` 被 MCP 协议独占，在代码里留一个 `console.log` 就可能把整个协议流打坏。这是硬约束，不是风格问题。
- **默认库路径固定在用户目录** `~/.claude/memory/agent.db`，不跟当前工作目录走。否则在不同的仓库里启动就会分叉出好几个互不相通的记忆库，比没记忆还乱。
- **WAL + `busy_timeout = 5000`**。同一时间可能有 Claude Code 和 Copilot 两个客户端读写同一个库，WAL 让读不阻塞写，`busy_timeout` 扛住短暂的写锁等待。
- **单文件即备份**。换机器直接拷 `agent.db` 就完事；WAL 模式下要么把 `-wal` 一起拷，要么先做一次 `PRAGMA wal_checkpoint(TRUNCATE);`。这比“向云端同步一份向量索引”省心太多。

## 现在的边界

这套东西不是没有短板，我清楚它会在哪儿出问题：

- 两个字的中文词走的是全表 `LIKE`，库再涨到几万条，短词查询会先变慢；
- 只有 `AND`，不支持 OR、同义词或词干化；中文不切词，单个词内部仍是连续子串匹配；
- 没有在多设备间自动同步，目前就是单机单文件，靠手动拷贝；
- 检索相关性只看关键词、重要性和 bm25，不懂语义。

但到目前为止，我实际用到的每一次检索都是“找那条确定的记录”，FTS5 加一层 LIKE 兜底已经完全够用。真有一天语义召回变成了瓶颈，再在 SQLite 旁边加一层 embedding 旁路也不迟——主数据模型和检索接口先定对，别一开始就把最简单的查询绑死在向量库上。
