# GosaGPT 2.0

Одна большая версия по Ultra Idea Vault + Full Behavior Style Guide.

- Поведение/стиль гайда вшиты в системный промпт (`Behavior.swift`): главное в начале, честность, умеренные эмодзи, режимы, проверка перед финалом.
- 18 режимов, реально меняющих инструкцию/инструменты: AUTO FAST THINK WEB INVESTIGATION DEEP RESEARCH VISION DOCUMENTS CODING LEARN WRITER TRANSLATOR VOICE OFFLINE COMPARE FACT CHECK PLANNER CREATIVE CRITIC.
- Presence System без фальшивых процентов, план этапов, очередь, отмена с частичным результатом.
- Паспорт ответа: модель, где считалось, время, ток/с, инструменты, источники, проверка, что неизвестно.
- Локальная LLM: llama.cpp (официальный XCFramework b6102, checksum pinned в CI) + Metal, каталог Qwen2.5 0.5B/1.5B/3B GGUF с размером/RAM до загрузки, прогресс/отмена/удаление, офлайн-стриминг. Работает без Apple Intelligence и без ключа.
- Apple Foundation Models если доступна; облако OpenAI-совместимое по ключу в Keychain, стриминг SSE.
- Реальный веб-поиск DuckDuckGo в веб-режимах, источники в паспорте; без источников синтез не выдумывается.
- Liquid Glass (iOS 26 glassEffect, fallback material), кнопка убрать клавиатуру везде, swipe-dismiss.
- Память явных фактов, OCR Vision, PDF постранично, голос ru-RU, ветвление/правка/перегенерация/закрепление, черновики, экспорт с паспортом, статус-центр, приватность.

Честные потолки: фон iOS ограничен; локальная модель слабее облачной и греет телефон; Apple Intelligence зависит от региона/настроек; веб-поиск без API ограничен DuckDuckGo.

Сборка: GitHub Actions, unsigned IPA для LiveContainer/sideload, iOS 17+.
