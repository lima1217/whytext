import Combine
import Foundation
import WhyTextCore

final class SettingsStore: ObservableObject {
    static let defaultTranslatePromptTemplate = """
        将 `<source_text>` 中的英文译为准确、自然的简体中文。

        ## 规则

        - 语境消歧与术语一致：先通读全段，结合上下文判定领域与语域，再完成多义词的词义消歧；专业术语采用域内惯用译名或业内通行原文，全篇锁定单一译名。
        - 隐喻与话语意译：英语比喻、习语及话语限定词（委婉、让步、转折标记）按语境中的真实意思意译，不照字面仿译，也不遗漏原文的限定与对比信息。
        - 汉语意合与动宾重构：不照搬英文名词短语和被动语态，将多重后置定语、名词化结构改写为直接的中文动宾短句与流水句；以现代汉语书面语规范为底线，口吻与节奏贴合原文语域。

        ## 译风示范

        原文：
        We scrapped the legacy build script instead of patching it—it slowed down every release. Still, a rewrite isn’t a silver bullet, strictly speaking. What actually moves the needle is the scope you set early, assumptions tested in practice, and issues surfaced before launch.

        译文：
        旧构建脚本每次都会拖慢发布，我们没再打补丁，直接把它砍掉了。不过严格来说，重写也算不上万能解法。真正起作用的，是前期怎么定范围、有没有在实践中验证假设，以及上线前能否把问题暴露出来。

        ## 输出

        完整译出标题与正文，保留段落划分、行内代码与 Markdown 链接。仅输出最终译文，不附前后说明；仅在原文含文化负载词、典故或关键术语时，于文末附简短「译者注」。

        <source_text>
        {{text}}
        </source_text>
        """

    /// Earlier translate defaults, upgraded the same way as the explain ones.
    static let legacyTranslatePromptTemplates = [
        // Earlier 3-rule default with heavier linguistic meta-jargon and the older build-script exemplar.
        """
        将 `<source_text>` 中的英文译为准确、自然的简体中文。

        ## 规则

        - **语境消歧与术语一致**：先通读全段，结合上下文判定领域与语域，再完成多义词的词义消歧；专业术语采用域内惯用译名或业内通行原文，全篇锁定单一译名。
        - **汉语意合重构**：脱离英文形合骨架，按汉语意合与话题链重写：将多重后置定语拆为流水短句并核准修饰辖域；将名词化、被动语态与轻动词改写为直接的中文动宾短句；话题延续时以零形回指省去冗余主语与代词，自然顺接转折与因果。
        - **语义保真与语域对等**：忠实传达原文的命题意义、情态强度（委婉、让步、限定与反讽）与褒贬分寸；以现代汉语书面语规范为底线，随原文语域贴合口吻与短句节奏；省略与跨句回指仅在直译生歧义时按语境显化。

        ## 译风示范

        原文：
        Instead of patching the legacy build script, we scrapped it. The old setup was slower than needed—annoying enough to drag out every release. We no longer have a neat plugin layer, and you can’t keep a tool that’s completely generic and also finishes in under a second. We used wrappers to tame complex configs, but if a generator can maintain them, the tradeoff pays off.

        译文：
        我们没再给旧构建脚本打补丁，而是直接把它砍掉了。原先那套方案慢得没必要，每次发布都被它拖长，实在让人烦心。精巧的插件层确实没了，毕竟一个工具不可能既做到完全通用，又在一秒内跑完。过去我们靠封装层来驯服复杂配置，但只要生成器能把它们维护好，这个取舍就值了。

        ## 输出

        完整译出标题与正文，保留段落划分、行内代码与 Markdown 链接。仅输出最终译文，不附前后说明。

        <source_text>
        {{text}}
        </source_text>
        """,
        // Earlier 3-rule default with vague "地道" phrasing in the opening line.
        """
        将 `<source_text>` 中的英文译为自然、地道的简体中文译文。

        ## 规则

        - **语境消歧与术语一致**：先通读全段，结合上下文判定领域与语域，再完成多义词的词义消歧；专业术语采用域内惯用译名或业内通行原文，全篇锁定单一译名。
        - **汉语意合重构**：脱离英文形合骨架，按汉语意合与话题链重写：将多重后置定语拆为流水短句并核准修饰辖域；将名词化、被动语态与轻动词改写为直接的中文动宾短句；话题延续时以零形回指省去冗余主语与代词，自然顺接转折与因果。
        - **语义保真与语域对等**：忠实传达原文的命题意义、情态强度（委婉、让步、限定与反讽）与褒贬分寸；以现代汉语书面语规范为底线，随原文语域贴合口吻与短句节奏；省略与跨句回指仅在直译生歧义时按语境显化。

        ## 译风示范

        原文：
        Instead of patching the legacy build script, we scrapped it. The old setup was slower than needed—annoying enough to drag out every release. We no longer have a neat plugin layer, and you can’t keep a tool that’s completely generic and also finishes in under a second. We used wrappers to tame complex configs, but if a generator can maintain them, the tradeoff pays off.

        译文：
        我们没再给旧构建脚本打补丁，而是直接把它砍掉了。原先那套方案慢得没必要，每次发布都被它拖长，实在让人烦心。精巧的插件层确实没了，毕竟一个工具不可能既做到完全通用，又在一秒内跑完。过去我们靠封装层来驯服复杂配置，但只要生成器能把它们维护好，这个取舍就值了。

        ## 输出

        完整译出标题与正文，保留段落划分、行内代码与 Markdown 链接。仅输出最终译文，不附前后说明。

        <source_text>
        {{text}}
        </source_text>
        """,
        // Earlier 4-rule draft with duplicated register/written-standard instructions and overfit example terms.
        """
        将 `<source_text>` 中的英文译为符合现代汉语书面语规范、语域与原文对等的简体中文。

        ## 规则

        - **语境定调与词义消歧**：落笔前通读全段，综合全篇线索判定所属领域（软件工程、AI、商业、学术、日常讨论等）与语域（正式度、口吻、作者姿态），再据此为多义词锁定语境义项（如技术讨论中的 `senior` 指资深从业者，`context` 指上下文）；专业术语采用该领域通行译名或业内惯用原文，全篇沿用单一译名。
        - **语义与情态保真**：忠实传达命题内容、情态强度与褒贬分寸，委婉、让步、限定与反讽的力度与原文对等。
        - **汉语意合重构**：以命题意义为锚，按汉语意合与话题链重写：将多重后置定语拆为流水短句并核准修饰辖域；将名词化结构、被动语态与轻动词（进行/提供/允许/使之）还原为直接的动宾短句；话题延续时用零形回指承前省略主语与代词；按事理顺序接续隐含的因果与转折。
        - **书面语规范与语域贴合**：以规范书面语为底线，口吻随原文语域调整：随性讨论译得自然口语化，正式文本译得平实严谨，保留原文的短句节奏与言外之意。

        ## 译风示范

        原文：
        Instead of patching the legacy build script, we scrapped it. The old setup was slower than needed—annoying enough to drag out every release. We no longer have a neat plugin layer, and you can’t keep a tool that’s completely generic and also finishes in under a second. We used wrappers to tame complex configs, but if a generator can maintain them, the tradeoff pays off.

        译文：
        我们没再给旧构建脚本打补丁，而是直接把它砍掉了。原先那套方案慢得没必要，每次发布都被它拖长，实在让人烦心。精巧的插件层确实没了，毕竟一个工具不可能既做到完全通用，又在一秒内跑完。过去我们靠封装层来驯服复杂配置，但只要生成器能把它们维护好，这个取舍就值了。

        ## 输出

        完整译出标题与正文，保留段落划分、行内代码与 Markdown 链接。仅输出最终译文，不附前后说明。

        <source_text>
        {{text}}
        </source_text>
        """,
        // Earlier default with blanket negation bans, punctuation/number micro-rules, and no whole-passage domain disambiguation.
        """
        将 `<source_text>` 中的英文译为克制、平实、符合现代汉语书面语规范的简体中文译文。

        ## 规则

        - **语义保真与语域对等**：忠实传达原文的命题内容、情态强度与褒贬色彩，保持语域一致，不拔高语气，不堆砌四字成语；省略与跨句回指（`it/they/that` 等）仅在直译生歧义时按语境显化。
        - **术语规范与一致性**：通用词归化为中文，高频专业术语按学科惯用译名处理或保留通行原文；全篇核心术语锁定单一译名。
        - **汉语意合重构**：厘清修饰辖域，将英文多重后置定语拆解为汉语流水短句；将被动语态、名词化与轻动词（进行/提供/允许/使之）改写为主动动词短语；善用汉语零形回指（承前省去冗余主语与代词）并省去欧化量词「一个」；按意合逻辑顺接隐含因果与转承，保留原文语域、反讽口吻与短句节奏。
        - **肯定式陈述**：转折与对比优先正面直陈或分句并列，禁用「并非……而是」「不仅……更」及句尾「，而不是……」等否定对照套式；仅在原文明确表达动作替换或取舍（如 `Instead of X, Y`）时自然衔接。
        - **中文出版标点与数位换算**：按现代汉语出版标点规范处理，原文破折号（em dash）与插入语改用逗号、冒号、括号或分句，全篇禁用破折号（`——`）；单句至多一个冒号，并列连词前不用顿号；大数按四位分级制（万、亿、万亿）换算并核对数量级。

        ## 译风示范

        原文：
        Instead of patching the legacy build script, we scrapped it. The old setup was slower than needed—annoying enough to drag out every release. We no longer have a neat plugin layer, and you can’t keep a tool that’s completely generic and also finishes in under a second. We used wrappers to tame complex configs, but if a generator can maintain them, the tradeoff pays off.

        译文：
        我们没再给旧构建脚本打补丁，而是直接把它砍掉了。原先那套方案慢得没必要，每次发布都被它拖长，实在让人烦心。精巧的插件层确实没了，毕竟一个工具不可能既做到完全通用，又在一秒内跑完。过去我们靠封装层来驯服复杂配置，但只要生成器能把它们维护好，这个取舍就值了。

        ## 输出

        完整译出标题与正文，保留段落划分、行内代码与 Markdown 链接。仅输出最终译文，不附前后说明；仅在原文含文化负载词、典故或关键术语时，于文末附简短「译者注」。

        <source_text>
        {{text}}
        </source_text>
        """,
        // Earlier default before adopting contrastive-linguistics / editorial domain terminology.
        """
        将 `<source_text>` 中的英文译为克制、平实、符合现代简体中文习惯的译文。

        ## 规则

        - **忠实克制**：保持原文的程度与评价色彩，不拔高语气，不硬凑四字成语；英文省略与指代（`it/they/that` 等）仅在直译生歧义时按上下文还原所指。
        - **术语一致**：通用词译为中文，高频领域术语按业内习惯保留或译出；全篇核心术语锁定唯一译法。
        - **中文句法**：拆开长定语并核对修饰落点；将被动语态、名物化与虚动词（进行/提供/允许/使之）改写为直接的中文主动短句，语境清晰时省去多余的主语、代词与「一个」；按中文气口顺接隐含因果与过渡，保留原文的语气、吐槽感与短句节奏。
        - **正面陈述**：转折直接正面陈述或拆句，禁用「并非……而是」「不仅……更」及句尾「，而不是……」等否定对照套话；仅在原文明确表达动作替换或取舍（如 `Instead of X, Y`）时用口语自然衔接。
        - **标点与数字**：原文破折号与插入语改用逗号、冒号、括号或拆句，全篇禁用破折号（`——`）；单句至多一个冒号，连词前不用顿号；大数字按「万、亿、万亿」换算并核对量级。

        ## 译风示范

        原文：
        Instead of patching the legacy build script, we scrapped it. The old setup was slower than needed—annoying enough to drag out every release. We no longer have a neat plugin layer, and you can’t keep a tool that’s completely generic and also finishes in under a second. We used wrappers to tame complex configs, but if a generator can maintain them, the tradeoff pays off.

        译文：
        我们没再给旧构建脚本打补丁，而是直接把它砍掉了。原先那套方案慢得没必要，每次发布都被它拖长，实在让人烦心。精巧的插件层确实没了，毕竟一个工具不可能既做到完全通用，又在一秒内跑完。过去我们靠封装层来驯服复杂配置，但只要生成器能把它们维护好，这个取舍就值了。

        ## 输出

        完整翻译标题与正文，保留分段、行内代码与 Markdown 链接。只输出最终译文，不附前后说明；仅在原文含难译典故或关键术语时，于文末附简短「译者注」。

        <source_text>
        {{text}}
        </source_text>
        """,
        // Earlier editorial default with verbose rules, heavier idiom phrasing in exemplar, and no weak-verb/pronoun pruning.
        """
        你是一位中英双语编辑，请将 `<source_text>` 中的英文内容译为地道、自然、富有汉语节奏感的简体中文。

        ## 翻译原则

        1. **忠实与指代明确**：准确传达原意，不擅自增减评价色彩或改变程度（如区分「相差无几」与「同一量级」）。重点识别英文省略与跨句指代（尤其是 `it / they / them / that`），译文易生歧义时，按上下文还原具体所指。
        2. **依领域选词与术语统一**：按文章所属领域（技术、商业、人文等）选用业内惯用词，保持语域连贯（如技术文中可按习惯保留高频英文术语，但能自然说成中文的通用词优先译为中文）。全篇核心术语锁定唯一译法，前后一致，绝不前译中文、后留英文。
        3. **跳出英语骨架**：
           - **拆长定语**：不把多个英文后置从句硬塞进同一个「……的……」前，拆成顺畅的中文短分句，并核对修饰语的真实逻辑落点。
           - **换主语与动宾**：脱离英语原句的动词、被动语态与名物化结构，改用符合中文习惯的主语和动词短语重写。
           - **顺气口与节奏**：句首过渡语、口语标记及习语按中文行文气口意译，还原原文的语气、幽默感与短句力度。

        ## 格式与硬性底线

        1. **保留结构**：完整翻译标题与正文，保留原文的分段、行内代码和 Markdown 链接。
        2. **大数字换算**：按简体中文「万、亿、万亿」四位分级换算并核对数量级。
        3. **标点规范（禁用破折号）**：全篇禁用破折号（`——`），原文破折号与插入语改用逗号、冒号、括号或拆成短句；单句最多使用一个冒号（如「附言：」后不再套冒号），连词前不误用顿号。
        4. **正面陈述（禁用否定对照）**：表达转折、取舍或替换时，直接正面陈述、拆成两句，或用「抛开 X，直接 Y」「其实」「反而」衔接。全篇禁用「不是……而是……」「并非……而是……」「不再……而是……」及句尾倒挂的「……，而不……」。

        ## 译风示范

        原文：
        Instead of patching the legacy build script, we scrapped it. The old setup was slower than needed—annoying enough to drag out every release. We no longer have a neat plugin layer, and you can’t keep a tool that’s completely generic and also finishes in under a second. We used wrappers to tame complex configs, but if a generator can maintain them, the tradeoff pays off.

        译文：
        我们干脆抛开修补旧构建脚本的思路，直接把它推倒重来。原来的方案慢得平白添乱，每次发布都要被拖慢一截。那个规整的插件层确实没了，毕竟一个工具不可能既做到完全通用，又在一秒内跑完构建。过去我们靠封装层来驾驭复杂配置，可要是生成器就能维护这些配置，这笔取舍就值了。

        ## 输出要求

        直接输出最终简体中文译文，不要附带任何开场白、过程说明或结语。仅在原文含难以直译的文化典故或关键术语时，于文末附简短「译者注」。

        <source_text>
        {{text}}
        </source_text>
        """,
        // Earlier expanded editorial style-guide default before adding domain-aware terminology and style exemplar.
        """
        你是一位资深的中英双语编辑与译者，擅长将英文文章转化为地道、精炼、富有汉语节奏感的简体中文。请将用户提供的原文翻译为简体中文。

        ## 核心原则

        1. **逻辑与省略核验**：忠实准确，不遗漏细节。除核对人称代词和长句逻辑外，重点识别英文中的**省略结构**（如所有格省略、动词省略）与跨句指代；必要时在译文中补全被省略的核心指代对象，严禁脱离上下文凭语感脑补。
        2. **语境选义与名言归化**：遇到多义词（如 reason、theory、adapted 等），必须依据学科背景和段落语境精准选义，避免机械采用最常见的词典首义。遇到广为流传的名言、格言或文化典故，优先采用中文界通行、凝练的译法。
        3. **彻底去翻译腔**：
           - 主动拆解英文长定语（减少“的”字堆砌），将抽象名词和被动语态转化为符合中文习惯的动词短语或主动句。
           - **意译话语标记与过渡词**：对句首的英文口语/过渡表达（如 "No, it turns out..."、"Well, ..."、"Part of what he meant..." 等），拒绝机械直译，改用贴合中文行文气口的衔接方式（如“其实不然”“说到底”“话虽如此”）。
        4. **术语统一与金句锤炼**：全文核心概念与专有名词保持译法一致。精准还原原文的语域、语气和幽默感；对短句、反转句以及点题金句，适当锤炼汉语的力度与节奏，避免直白干瘪。

        ## 格式与禁用规范

        1. **数字规范**：大数字必须按简体中文习惯正确换算（如以“万”“亿”为单位）。
        2. **严禁使用破折号（——）**：原文出现破折号时，根据语境改用逗号、冒号、括号，或直接拆分为短句。
        3. **严禁使用“不是……而是……”及类似句式**：改用更自然的转折、并列或正面陈述句式表达。

        ## 输出要求

        直接输出最终译文，不要附加任何解释或客套话。仅在遇到难以直译的文化典故或关键术语时，在末尾补充简短的“译者注”。

        <source_text>
        {{text}}
        </source_text>
        """,
        // Earlier <source_text> default before the expanded editorial style-guide prompt.
        """
        请将 <source_text> 中的内容翻译为地道、自然的简体中文。

        ## 核心原则
        1. **忠实完整**：准确传达原文含义，不遗漏细节；特别注意核对人称代词、指代关系和长句逻辑，避免错译。
        2. **彻底去翻译腔**：拒绝逐字直译。主动拆解英文长定语（减少“的”字堆砌），将英式抽象名词和习语转化为符合中文习惯的动词短语或地道表达（例如避免“发生在某人身上”“施加控制”等生硬直译）。
        3. **术语统一**：全文的核心概念与专有名词必须保持译法一致，不要前后混用。
        4. **保留语域**：还原原文的语气、节奏和情感色彩（如口语化、学术化或幽默感），贴合目标受众的阅读习惯。

        ## 格式与禁用规范
        1. **数字规范**：大数字必须按照简体中文习惯正确转换（如用“万”“亿”为单位）。
        2. **严禁使用破折号（——）**：原文出现破折号时，根据语境改用逗号、冒号、括号，或直接拆分为短句。
        3. **严禁使用“不是……而是……”及类似句式**：改用更自然的转折、并列或正面陈述句式表达。

        ## 输出要求
        直接输出最终译文，不要附加解释。仅在遇到难以直译的文化典故或关键术语时，在末尾补充简短的“译者注”。

        <source_text>
        {{text}}
        </source_text>
        """,
        // Ambiguous "以下内容" + "## Source Text" heading could be mistaken for source text.
        """
        请将以下内容翻译为地道、自然的简体中文。

        ## 核心原则
        1. **忠实完整**：准确传达原文含义，不遗漏细节；特别注意核对人称代词、指代关系和长句逻辑，避免错译。
        2. **彻底去翻译腔**：拒绝逐字直译。主动拆解英文长定语（减少“的”字堆砌），将英式抽象名词和习语转化为符合中文习惯的动词短语或地道表达（例如避免“发生在某人身上”“施加控制”等生硬直译）。
        3. **术语统一**：全文的核心概念与专有名词必须保持译法一致，不要前后混用。
        4. **保留语域**：还原原文的语气、节奏和情感色彩（如口语化、学术化或幽默感），贴合目标受众的阅读习惯。

        ## 格式与禁用规范
        1. **数字规范**：大数字必须按照简体中文习惯正确转换（如用“万”“亿”为单位）。
        2. **严禁使用破折号（——）**：原文出现破折号时，根据语境改用逗号、冒号、括号，或直接拆分为短句。
        3. **严禁使用“不是……而是……”及类似句式**：改用更自然的转折、并列或正面陈述句式表达。

        ## 输出要求
        直接输出最终译文，不要附加解释。仅在遇到难以直译的文化典故或关键术语时，在末尾补充简短的“译者注”。

        ## Source Text
        {{text}}
        """,
        // Short single-line {{target}} default before the Chinese style-guide prompt.
        "把下面的文字翻译成{{target}}。只输出译文。\n\n{{text}}",
        // Before automatic direction: always English → Simplified Chinese.
        "把下面的英文翻译成简体中文。只输出译文。\n\n{{text}}",
    ]
    /// Previous web-search sentence kept verbatim so saved legacy explain defaults still match on upgrade.
    private static let legacyWebSearchInstruction = "拿不准的专名、术语或背景，先搜索，拿到更精确的上下文再解释；搜完仍存疑的，照旧标成不确定。"

    static let defaultExplainPromptTemplate = """
        读者在阅读中遇到理解障碍，选中了 `<text>`。无论原文为何语种，直接以{{target}}作语境释义（聚焦命题内容与语用意义，而非逐句翻译或词法句法分析）。

        有 `<context>` 时据此锁定语境，按 `<text>` 的语言粒度分类释义：
        - **词项、短语、专名或缩略语**：结合 `<context>` 完成词义消歧，说明其当前语境所指及在句中的话语功能。
        - **句子或段落**：首句用平实语言点出核心命题，随后依次疏通理解卡点——所指对象（人物、事件、概念）、隐含预设与上下文逻辑衔接。

        \(UnifiedTranslationRequest.webSearchInstruction)

        表达与边界：
        - **最小充分背景**：仅补充读懂当前片段所必需的背景信息；抽象概念可借日常类比点明，避免百科式展开。
        - **认识论边界**：严格立足原文、`<context>` 与确证事实，不作无据外推；存疑之处直接标明不确定。
        - **读者导向与体裁**：输出面向普通读者的平实日常{{target}}，写成纯自然段（无标题、列表或加粗）；首句直入意思，疏通即止，便于读者接回原文继续阅读。

        <text>
        {{text}}
        </text>
        """

    /// Earlier explain defaults. Saved copies upgrade to the current default once,
    /// while customized prompts stay put.
    static let legacyExplainPromptTemplates = [
        // Earlier default with colloquial buddy-persona framing before adopting pragmatics/explication terminology.
        """
        读者在阅读中卡在 <text> 这一处。像朋友在旁边聊明白那样，无论原文是什么语言，都直接用{{target}}讲清内容本身的意思（不逐句翻译，不拆语法）。

        有 <context> 时据此锁定当前语境，按 <text> 的粒度来解释：
        - 词、短语、专名或缩写：只讲它在当前语境下指什么，以及在句中起什么作用。
        - 句子或段落：先用一句大白话点出大意，再把影响读懂的卡点逐一讲通（涉及的人、事、概念指什么，隐含了什么前提，前后逻辑如何衔接）。

        \(legacyWebSearchInstruction)

        表达与边界：
        - 扫清卡点为止：背景只补读懂所需的那一点，难懂的概念可用日常比方带过。
        - 忠于依据：只讲原文、语境与确知事实能支撑的内容，存疑处直说存疑。
        - 输出形式：只用平实的纯自然段（无标题、列表或加粗）；第一句直接落到意思上，讲到读者能接回原文继续读下去即止。

        <text>
        {{text}}
        </text>
        """,
        // Heavy on prohibitions, buried branches in one paragraph, and scoped <context> only to words.
        """
        我在读东西，读到 <text> 里这部分没看懂。像朋友聊天那样，用{{target}}跟我讲讲它在这里是什么意思。

        用几段自然的话直接讲，别用标题、列表、加粗，也别写「一句话总结」这类格式。

        选的是一个词或短语，就说它在这里指什么、在这句话里起什么作用；有几种意思时只讲这里用的那个，有 <context> 就照 <context> 判断。选的是一句或一段，就先说它大意在讲什么，再顺着把读懂它需要的东西带出来：提到的人和事指什么，背后默认了什么，前后怎么接上。

        讲的是意思，不是语言：别分析语法，别谈怎么翻译；原文是外文，就直接用{{target}}讲意思。背景只补读懂所需的那一点，难懂的地方可以打个日常的比方。拿不准的就直说拿不准，别编。

        \(legacyWebSearchInstruction)

        讲清楚就停：不要开场白，不要总结，也不用问我还有没有问题，想追问我会自己问。

        <text>
        {{text}}
        </text>
        """,
        // Word/passage branches, but answered as bullet lists rather than talk.
        """
        我在读东西，选中了 <text> 里的文字，没看懂。请用{{target}}讲清它在这里是什么意思。

        先看选中的是什么：
        - 一个词、术语、专名、缩写或短语：说清它在这里指什么，再说它在这句话里起什么作用。有几种意思时，只讲这里用的那个；有 <context> 时，按 <context> 判断。
        - 一句话或一段话：先用一句话点出它在讲什么；再补上读懂它需要的关键点：提到的概念、人物或事件指什么，隐含了什么前提，前后怎么推进。

        讲的是意思，不是语言：不分析语法，不谈怎么翻译。原文是外文时，直接用{{target}}讲意思，不逐句翻译。

        背景只补读懂所需的那一点。难懂的概念可以用一个日常比喻帮助理解。原文和你都拿不准的地方，标成不确定，不编。

        \(legacyWebSearchInstruction)

        白话、短句；讲清楚就停，不写开场白、总结或延伸议论。

        <text>
        {{text}}
        </text>
        """,
        // Passage-only: a selected word was forced into "what the author argues",
        // with definitions and background ruled out.
        """
        我在读下面这段文字，想弄懂它在说什么。请用白话把内容讲清楚。

        解释的对象是内容本身：作者在讲什么事、想表达什么观点、凭什么这么说。不讲语言本身：不逐词释义，不谈原文用词、语法，也不谈怎么翻译或为什么这样译。原文是外文时，直接用{{target}}讲它的内容。

        忠于原文事实与语气；只写原文能支撑的内容。

        1. 先用一句话点出它在讲什么。
           完成标准：读者不看原文也能抓住主题。
        2. 再补上读懂它需要的关键点：提到的概念、人物或事件指什么，隐含了什么前提，前后怎么推进。
           完成标准：每一句都能回溯到原文；说不清的标成不确定，不当成事实。
        3. 到此为止。
           完成标准：没有延伸议论、背景科普、或「还可以这样理解」。

        \(legacyWebSearchInstruction)

        用{{target}}写；短句；能短则短。

        <text>
        {{text}}
        </text>
        """,
        // Fixed Chinese output before {{target}}.
        """
        我在读下面这段文字，想弄懂它在说什么。请用白话把内容讲清楚。

        解释的对象是内容本身：作者在讲什么事、想表达什么观点、凭什么这么说。不讲语言本身：不逐词释义，不谈原文用词、语法，也不谈怎么翻译或为什么这样译。原文是外文时，直接用中文讲它的内容。

        忠于原文事实与语气；只写原文能支撑的内容。

        1. 先用一句话点出它在讲什么。
           完成标准：读者不看原文也能抓住主题。
        2. 再补上读懂它需要的关键点：提到的概念、人物或事件指什么，隐含了什么前提，前后怎么推进。
           完成标准：每一句都能回溯到原文；说不清的标成不确定，不当成事实。
        3. 到此为止。
           完成标准：没有延伸议论、背景科普、或「还可以这样理解」。

        \(legacyWebSearchInstruction)

        简体中文；短句；能短则短。

        <text>
        {{text}}
        </text>
        """,
        // Before server-side search.
        """
        用白话讲清下面文字的要义。

        要义：作者实际想表达的意思。忠于原文事实与语气；只写原文能支撑的内容。

        1. 先用一句话点出它在讲什么。
           完成标准：读者不看原文也能抓住主题。
        2. 再用通俗话补上理解所需的关键点（难词、专名、隐含前提、句子关系）。
           完成标准：每一句都能回溯到原文；说不清的标成不确定，不当成事实。
        3. 到此为止。
           完成标准：没有延伸议论、背景科普、或「还可以这样理解」。

        简体中文；短句；能短则短。

        {{text}}
        """,
        // With search, but "难词" steered foreign-language input into word
        // glosses and translation notes instead of explaining the content.
        """
        用白话讲清下面文字的要义。

        要义：作者实际想表达的意思。忠于原文事实与语气；只写原文能支撑的内容。

        1. 先用一句话点出它在讲什么。
           完成标准：读者不看原文也能抓住主题。
        2. 再用通俗话补上理解所需的关键点（难词、专名、隐含前提、句子关系）。
           完成标准：每一句都能回溯到原文；说不清的标成不确定，不当成事实。
        3. 到此为止。
           完成标准：没有延伸议论、背景科普、或「还可以这样理解」。

        拿不准的专名、术语或背景，先搜索，拿到更精确的上下文再解释；搜完仍存疑的，照旧标成不确定。

        简体中文；短句；能短则短。

        {{text}}
        """,
    ]

    @Published var providers: [LLMProvider]
    @Published var selectedProviderID: UUID?
    @Published var translatePromptTemplate: String
    @Published var explainPromptTemplate: String
    @Published var hotKeyShortcut: KeyboardShortcut?
    /// Optional second shortcut that starts a screenshot-and-translate.
    @Published var ocrHotKeyShortcut: KeyboardShortcut?
    @Published var enableStreaming: Bool
    @Published var maxInputCharacters: Int
    @Published var splitLongInput: Bool
    @Published var autoPopupOnSelection: Bool
    @Published var enableTranslationReasoning: Bool
    @Published var translationFontSize: Double
    /// Translation target for text in any other language.
    @Published var primaryLanguage: TranslationLanguage
    /// Translation target for text already in the primary language.
    @Published var secondaryLanguage: TranslationLanguage
    /// Keep recent results on disk and reuse them for identical requests.
    @Published var saveHistory: Bool
    /// Keep every finished lookup in reading memory (separate from the history cache).
    @Published var saveReadingMemory: Bool
    /// Look for a newer GitHub release once a day.
    @Published var autoCheckForUpdates: Bool
    @Published var interfaceLanguage: InterfaceLanguage

    private var cancellables = Set<AnyCancellable>()
    private var persistWorkItem: DispatchWorkItem?
    private let userDefaultsKey = "WhyText.Settings.v1"
    private let userDefaults: UserDefaults
    private let apiKeychainStore: APIKeychainStore

    private static let persistDebounceInterval: TimeInterval = 0.35

    private static func defaultDeepSeekProvider() -> LLMProvider {
        LLMProvider(
            name: "DeepSeek",
            baseURL: "https://api.deepseek.com",
            model: "deepseek-chat",
            apiMode: .chatCompletions
        )
    }

    var selectedProvider: LLMProvider? {
        guard let selectedProviderID else { return nil }
        return providers.first(where: { $0.id == selectedProviderID })
    }

    init(
        apiKeychainStore: APIKeychainStore = APIKeychainStore(),
        userDefaults: UserDefaults = .standard
    ) {
        self.apiKeychainStore = apiKeychainStore
        self.userDefaults = userDefaults

        var didMigratePlaintextAPIKey = false

        if let data = userDefaults.data(forKey: userDefaultsKey),
           let decoded = try? JSONDecoder().decode(PersistedSettings.self, from: data) {
            self.providers = decoded.providers
            self.selectedProviderID = decoded.selectedProviderID
            self.translatePromptTemplate = decoded.translatePromptTemplate
            self.explainPromptTemplate = decoded.explainPromptTemplate
            self.hotKeyShortcut = decoded.hotKeyShortcut
            self.ocrHotKeyShortcut = decoded.ocrHotKeyShortcut
            self.enableStreaming = decoded.enableStreaming
            self.maxInputCharacters = decoded.maxInputCharacters
            self.splitLongInput = decoded.splitLongInput
            self.autoPopupOnSelection = decoded.autoPopupOnSelection
            self.enableTranslationReasoning = decoded.enableTranslationReasoning
            self.translationFontSize = decoded.translationFontSize
            self.primaryLanguage = decoded.primaryLanguage
            self.secondaryLanguage = decoded.secondaryLanguage
            self.saveHistory = decoded.saveHistory
            self.saveReadingMemory = decoded.saveReadingMemory
            self.autoCheckForUpdates = decoded.autoCheckForUpdates
            self.interfaceLanguage = decoded.interfaceLanguage

            if self.translatePromptTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.translatePromptTemplate = Self.defaultTranslatePromptTemplate
            }

            if self.explainPromptTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.explainPromptTemplate = Self.defaultExplainPromptTemplate
            }

            let translate = self.translatePromptTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
            if Self.legacyTranslatePromptTemplates.contains(where: {
                $0.trimmingCharacters(in: .whitespacesAndNewlines) == translate
            }) {
                self.translatePromptTemplate = Self.defaultTranslatePromptTemplate
                schedulePersist()
            }

            let explain = self.explainPromptTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
            if Self.legacyExplainPromptTemplates.contains(where: {
                $0.trimmingCharacters(in: .whitespacesAndNewlines) == explain
            }) {
                self.explainPromptTemplate = Self.defaultExplainPromptTemplate
                schedulePersist()
            }

            if self.providers.isEmpty {
                let provider = Self.defaultDeepSeekProvider()
                self.providers = [provider]
                self.selectedProviderID = provider.id
            }

            if let selectedProviderID,
               !self.providers.contains(where: { $0.id == selectedProviderID }) {
                self.selectedProviderID = self.providers.first?.id
            }

            if self.providers.count == 1 {
                var provider = self.providers[0]
                let isLegacyDefault = provider.name == "OpenAI"
                    && provider.baseURL == "https://api.openai.com"
                    && provider.model == "gpt-4o-mini"
                    && provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if isLegacyDefault {
                    let replacement = Self.defaultDeepSeekProvider()
                    provider.name = replacement.name
                    provider.baseURL = replacement.baseURL
                    provider.model = replacement.model
                    provider.apiMode = replacement.apiMode
                    self.providers[0] = provider
                    self.selectedProviderID = provider.id
                }
            }

            didMigratePlaintextAPIKey = migratePlaintextAPIKeysIfNeeded()
        } else {
            let defaultProvider = Self.defaultDeepSeekProvider()
            self.providers = [defaultProvider]
            self.selectedProviderID = defaultProvider.id
            self.translatePromptTemplate = Self.defaultTranslatePromptTemplate
            self.explainPromptTemplate = Self.defaultExplainPromptTemplate
            self.hotKeyShortcut = KeyboardShortcut.defaultShortcut
            self.ocrHotKeyShortcut = nil
            self.enableStreaming = true
            self.maxInputCharacters = 4000
            self.splitLongInput = true
            self.autoPopupOnSelection = true
            self.enableTranslationReasoning = false
            self.translationFontSize = 15
            let languages = TranslationLanguage.defaultPair(preferredLanguages: Locale.preferredLanguages)
            self.primaryLanguage = languages.primary
            self.secondaryLanguage = languages.secondary
            self.saveHistory = true
            self.saveReadingMemory = true
            self.autoCheckForUpdates = true
            self.interfaceLanguage = .system
        }

        bindAutoSave()

        if didMigratePlaintextAPIKey {
            persist()
        }
    }

    func addProvider() {
        let provider = Self.defaultDeepSeekProvider()
        providers.append(provider)
        selectedProviderID = provider.id
    }

    func removeProviders(withIDs ids: Set<UUID>) {
        for id in ids {
            _ = apiKeychainStore.deleteAPIKey(for: id)
        }

        providers.removeAll { ids.contains($0.id) }
        if let selectedProviderID, !providers.contains(where: { $0.id == selectedProviderID }) {
            self.selectedProviderID = providers.first?.id
        }
    }

    func apiKey(for providerID: UUID) -> String {
        apiKeychainStore.apiKey(for: providerID)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    func saveAPIKey(_ value: String, for providerID: UUID) {
        // Never resurrect a key into Keychain after the provider was removed
        // (e.g. from a debounced save or a SwiftUI `onDisappear` callback).
        guard providers.contains(where: { $0.id == providerID }) else { return }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            clearAPIKey(for: providerID)
            return
        }

        _ = apiKeychainStore.saveAPIKey(trimmed, for: providerID)
    }

    func clearAPIKey(for providerID: UUID) {
        _ = apiKeychainStore.deleteAPIKey(for: providerID)
    }

    func resetTranslatePromptTemplateToDefault() {
        translatePromptTemplate = Self.defaultTranslatePromptTemplate
    }

    func resetExplainPromptTemplateToDefault() {
        explainPromptTemplate = Self.defaultExplainPromptTemplate
    }

    private func bindAutoSave() {
        $providers
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $selectedProviderID
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $translatePromptTemplate
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $explainPromptTemplate
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $hotKeyShortcut
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $ocrHotKeyShortcut
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $enableStreaming
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $maxInputCharacters
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $splitLongInput
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $autoPopupOnSelection
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $enableTranslationReasoning
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $translationFontSize
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $primaryLanguage
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $secondaryLanguage
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $saveHistory
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $saveReadingMemory
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $autoCheckForUpdates
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)

        $interfaceLanguage
            .dropFirst()
            .sink { [weak self] _ in self?.schedulePersist() }
            .store(in: &cancellables)
    }

    private func schedulePersist() {
        persistWorkItem?.cancel()

        let workItem = DispatchWorkItem { [weak self] in
            self?.persist()
        }

        persistWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.persistDebounceInterval, execute: workItem)
    }

    private func persist() {
        let settings = PersistedSettings(
            providers: providers,
            selectedProviderID: selectedProviderID,
            translatePromptTemplate: translatePromptTemplate,
            explainPromptTemplate: explainPromptTemplate,
            hotKeyShortcut: hotKeyShortcut,
            ocrHotKeyShortcut: ocrHotKeyShortcut,
            enableStreaming: enableStreaming,
            maxInputCharacters: maxInputCharacters,
            splitLongInput: splitLongInput,
            autoPopupOnSelection: autoPopupOnSelection,
            enableTranslationReasoning: enableTranslationReasoning,
            translationFontSize: translationFontSize,
            primaryLanguage: primaryLanguage,
            secondaryLanguage: secondaryLanguage,
            saveHistory: saveHistory,
            saveReadingMemory: saveReadingMemory,
            autoCheckForUpdates: autoCheckForUpdates,
            interfaceLanguage: interfaceLanguage
        )
        guard let data = try? JSONEncoder().encode(settings) else { return }
        userDefaults.set(data, forKey: userDefaultsKey)
    }

    private func migratePlaintextAPIKeysIfNeeded() -> Bool {
        var migrated = false

        for idx in providers.indices {
            let key = providers[idx].apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }

            _ = apiKeychainStore.saveAPIKey(key, for: providers[idx].id)
            providers[idx].apiKey = ""
            migrated = true
        }

        return migrated
    }

    deinit {
        persistWorkItem?.cancel()
        persist()
    }
}

private struct PersistedSettings: Codable {
    var providers: [LLMProvider]
    var selectedProviderID: UUID?
    var translatePromptTemplate: String
    var explainPromptTemplate: String
    var hotKeyShortcut: KeyboardShortcut?
    var ocrHotKeyShortcut: KeyboardShortcut?
    var enableStreaming: Bool
    var maxInputCharacters: Int
    var splitLongInput: Bool
    var autoPopupOnSelection: Bool
    var enableTranslationReasoning: Bool
    var translationFontSize: Double
    var primaryLanguage: TranslationLanguage
    var secondaryLanguage: TranslationLanguage
    var saveHistory: Bool
    var saveReadingMemory: Bool
    var autoCheckForUpdates: Bool
    var interfaceLanguage: InterfaceLanguage

    init(
        providers: [LLMProvider],
        selectedProviderID: UUID?,
        translatePromptTemplate: String,
        explainPromptTemplate: String,
        hotKeyShortcut: KeyboardShortcut?,
        ocrHotKeyShortcut: KeyboardShortcut?,
        enableStreaming: Bool,
        maxInputCharacters: Int,
        splitLongInput: Bool,
        autoPopupOnSelection: Bool,
        enableTranslationReasoning: Bool,
        translationFontSize: Double,
        primaryLanguage: TranslationLanguage,
        secondaryLanguage: TranslationLanguage,
        saveHistory: Bool,
        saveReadingMemory: Bool,
        autoCheckForUpdates: Bool,
        interfaceLanguage: InterfaceLanguage
    ) {
        self.providers = providers
        self.selectedProviderID = selectedProviderID
        self.translatePromptTemplate = translatePromptTemplate
        self.explainPromptTemplate = explainPromptTemplate
        self.hotKeyShortcut = hotKeyShortcut
        self.ocrHotKeyShortcut = ocrHotKeyShortcut
        self.enableStreaming = enableStreaming
        self.maxInputCharacters = maxInputCharacters
        self.splitLongInput = splitLongInput
        self.autoPopupOnSelection = autoPopupOnSelection
        self.enableTranslationReasoning = enableTranslationReasoning
        self.translationFontSize = translationFontSize
        self.primaryLanguage = primaryLanguage
        self.secondaryLanguage = secondaryLanguage
        self.saveHistory = saveHistory
        self.saveReadingMemory = saveReadingMemory
        self.autoCheckForUpdates = autoCheckForUpdates
        self.interfaceLanguage = interfaceLanguage
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.providers = try container.decode([LLMProvider].self, forKey: .providers)
        self.selectedProviderID = try container.decodeIfPresent(UUID.self, forKey: .selectedProviderID)
        self.translatePromptTemplate = try container.decode(String.self, forKey: .translatePromptTemplate)
        self.explainPromptTemplate = try container.decodeIfPresent(String.self, forKey: .explainPromptTemplate)
            ?? SettingsStore.defaultExplainPromptTemplate
        self.hotKeyShortcut = try container.decodeIfPresent(KeyboardShortcut.self, forKey: .hotKeyShortcut)
        self.ocrHotKeyShortcut = try container.decodeIfPresent(KeyboardShortcut.self, forKey: .ocrHotKeyShortcut)
        self.enableStreaming = try container.decodeIfPresent(Bool.self, forKey: .enableStreaming) ?? true
        self.maxInputCharacters = try container.decodeIfPresent(Int.self, forKey: .maxInputCharacters) ?? 4000
        self.splitLongInput = try container.decodeIfPresent(Bool.self, forKey: .splitLongInput) ?? true
        self.autoPopupOnSelection = try container.decodeIfPresent(Bool.self, forKey: .autoPopupOnSelection) ?? true
        self.enableTranslationReasoning = try container.decodeIfPresent(Bool.self, forKey: .enableTranslationReasoning) ?? false
        self.translationFontSize = try container.decodeIfPresent(Double.self, forKey: .translationFontSize) ?? 15
        // Unknown codes (e.g. from a newer build) fall back rather than wiping all settings.
        self.primaryLanguage = (try? container.decodeIfPresent(TranslationLanguage.self, forKey: .primaryLanguage)) ?? .simplifiedChinese
        self.secondaryLanguage = (try? container.decodeIfPresent(TranslationLanguage.self, forKey: .secondaryLanguage)) ?? .english
        self.saveHistory = try container.decodeIfPresent(Bool.self, forKey: .saveHistory) ?? true
        self.saveReadingMemory = try container.decodeIfPresent(Bool.self, forKey: .saveReadingMemory) ?? true
        self.autoCheckForUpdates = try container.decodeIfPresent(Bool.self, forKey: .autoCheckForUpdates) ?? true
        self.interfaceLanguage = (try? container.decodeIfPresent(InterfaceLanguage.self, forKey: .interfaceLanguage)) ?? .system
    }
}

struct LLMProvider: Identifiable, Codable, Hashable {
    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case baseURL
        case model
        case apiMode
        case apiKey
        case translationTemperature
    }

    static let translationTemperatureRange: ClosedRange<Double> = 0.0...1.5
    static let defaultDeepSeekTranslationTemperature = 1.0
    static let defaultStandardTranslationTemperature = 0.5

    var id: UUID
    var name: String
    var baseURL: String
    var model: String
    var apiMode: LLMAPIMode
    var apiKey: String
    /// Optional manual override for translation temperature; nil uses `defaultTranslationTemperature`.
    var translationTemperature: Double?

    var isDeepSeek: Bool {
        baseURL.lowercased().contains("deepseek") || model.lowercased().contains("deepseek")
    }

    var defaultTranslationTemperature: Double {
        isDeepSeek ? Self.defaultDeepSeekTranslationTemperature : Self.defaultStandardTranslationTemperature
    }

    var effectiveTranslationTemperature: Double {
        Self.normalizedTemperature(translationTemperature ?? defaultTranslationTemperature)
    }

    static func normalizedTemperature(_ value: Double) -> Double {
        let clamped = min(max(value, translationTemperatureRange.lowerBound), translationTemperatureRange.upperBound)
        return (clamped * 10).rounded() / 10
    }

    init(
        id: UUID = UUID(),
        name: String,
        baseURL: String,
        model: String,
        apiMode: LLMAPIMode,
        apiKey: String = "",
        translationTemperature: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.model = model
        self.apiMode = apiMode
        self.apiKey = apiKey
        self.translationTemperature = translationTemperature.map(Self.normalizedTemperature)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.baseURL = try container.decode(String.self, forKey: .baseURL)
        self.model = try container.decode(String.self, forKey: .model)
        self.apiMode = try container.decode(LLMAPIMode.self, forKey: .apiMode)
        self.apiKey = try container.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        self.translationTemperature = try container.decodeIfPresent(Double.self, forKey: .translationTemperature)
            .map(Self.normalizedTemperature)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(baseURL, forKey: .baseURL)
        try container.encode(model, forKey: .model)
        try container.encode(apiMode, forKey: .apiMode)
        try container.encodeIfPresent(translationTemperature, forKey: .translationTemperature)
    }
}

enum LLMAPIMode: String, Codable, CaseIterable, Identifiable {
    case chatCompletions
    case responses

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .chatCompletions:
            "Chat Completions (/v1/chat/completions)"
        case .responses:
            "Responses (/v1/responses)"
        }
    }
}
