SELECT now();

-- ----------------------------
-- Records of menu
-- ----------------------------
INSERT INTO "menu"("id", "sort", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "type", "visible", "deleted", "parent_menu_id")
VALUES (18, 1, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]', '[]', '概览', 'overview', 'PAGE', 't', 'f', NULL),
        (1, 2, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]', '[]', '评测方案', 'evaluation_scheme', 'PAGE', 't', 'f', NULL),
        (2, 3, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]', '[]', '评测任务', 'evaluation_task','PAGE', 't', 'f', NULL), -- 弃用，出于兼容性保留
        (3, 4, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]', '[]', '模型管理', 'model_management','PAGE', 't', 'f', NULL),
        (4, 5, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]', '[]', '题库管理', 'question_bank','PAGE', 't', 'f', NULL),
        (5, 6, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]', '[]', '标准管理', 'standard_management','PAGE', 't', 'f', NULL),
        (6, 7, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]', '[]', '管理中心', 'management_hub','MENU', 't', 'f', NULL),
        (15, 8, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]', '[]', '语料管理', 'corpus_management','PAGE', 't', 'f', NULL),
        (13, 9, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]', '[]', '评测专题', 'evaluation_tasks','MENU', 't', 'f', NULL),
        (12, 10, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]', '[]', '首页', 'home_page','PAGE', 't', 'f', NULL), -- 弃用，出于兼容性保留
        (14, 1, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]', '[]', 'LLMs评测', 'llms_task','PAGE', 't', 'f', 13), -- 弃用，出于兼容性保留
        (19, 1, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]', '[]', '语料评测', 'corpus_task','PAGE', 't', 'f', NULL),
        (16, 2, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]', '[]', '文生文评测', 'llm_task','PAGE', 't', 'f', 13),
        (17, 3, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]', '[]', '文生图评测', 't2i_task','PAGE', 't', 'f', 13),
        (10, 4, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]', '[]', 'RAG评测', 'rag_task','PAGE', 't', 'f', 13),
        (11, 5, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]', '[]', 'AI Agent评测', 'agent_task','PAGE', 't', 'f', 13),
        (7, 1, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]', '[3]', '我的组织', 'organization_management','PAGE', 't', 'f', 6),
        (8, 2, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]', '[22, 23, 24]', '日志管理', 'log_management','PAGE', 't', 'f', 6),
        (9, 3, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]', '[]', '个人中心', 'user_profile','PAGE', 't', 'f', 6)
    ON CONFLICT(id) DO UPDATE SET visible = EXCLUDED.visible, sort = EXCLUDED.sort;
SELECT setval('public.menu_id_seq', (SELECT MAX(id) FROM menu));
