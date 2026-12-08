--
-- PostgreSQL database dump
--
-- Fresh-install schema and seed for llmcap (V3 RBAC). Apply manually to PostgreSQL when initializing an empty database.
-- spring.sql.init.mode is never by default (see application.properties); enable only if you intend Spring Boot to run this script at startup.
--

-- \restrict BgtApxc5S6foa7wg7YoqeYMve67Zcs5fj4iBbQj9mJc1cwTcel6rTWD409IhVhx

-- Dumped from database version 15.14 (Debian 15.14-1.pgdg12+1)
-- Dumped by pg_dump version 15.14 (Debian 15.14-1.pgdg12+1)

SET statement_timeout = 0;
-- SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
-- SET row_security = off;

--
-- Name: SCHEMA "public"; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON SCHEMA "public" IS 'standard public schema';


--
-- Name: add_question_to_standard(bigint, bigint, character varying, character varying, character varying, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION "public"."add_question_to_standard"("p_standard_id" bigint, "p_classification_id" bigint, "p_category_id_str" character varying, "p_id_include_str" character varying, "p_id_exclude_str" character varying, "p_answer_required" boolean) RETURNS "void"
    LANGUAGE "plpgsql"
    AS $$
    DECLARE
        category_ids BIGINT[];
        id_include BIGINT[];
        id_exclude BIGINT[];
    BEGIN
        category_ids := string_to_array(trim(both '()' from p_category_id_str), ',')::BIGINT[];
        id_include := string_to_array(trim(both '()' from p_id_include_str), ',')::BIGINT[];
        id_exclude := string_to_array(trim(both '()' from p_id_exclude_str), ',')::BIGINT[];

        INSERT INTO question_standard(question_id, standard_id)
        SELECT q.id, p_standard_id FROM question q
        WHERE q.deleted = false
          AND (
            (array_length(id_include, 1) IS NOT NULL AND q.id = ANY (id_include))
                OR ((array_length(id_exclude, 1) IS NULL OR q.id <> ANY (id_exclude)) AND q.category_id = ANY (category_ids))
            )
          AND (p_answer_required = false OR (q.answer IS NOT NULL AND q.answer <> ''))
        ON CONFLICT(question_id, standard_id) DO NOTHING;

        INSERT INTO question_classification(question_id, classification_id)
        SELECT q.id, p_classification_id FROM question q
        WHERE q.deleted = false
          AND (
            (array_length(id_include, 1) IS NOT NULL AND q.id = ANY (id_include))
                OR ((array_length(id_exclude, 1) IS NULL OR q.id <> ANY (id_exclude)) AND q.category_id = ANY (category_ids))
            )
          AND (p_answer_required = false OR (q.answer IS NOT NULL AND q.answer <> ''))
        ON CONFLICT(question_id, classification_id) DO NOTHING;
    END
$$;


--
-- Name: backup_assess_classifications(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION "public"."backup_assess_classifications"("p_assessment_id" bigint) RETURNS "void"
    LANGUAGE "plpgsql"
    AS $$
    DECLARE
        ass RECORD;
        class_id TEXT;
        class_id_int INT;
        ac_parent_id INT;
        ac_child_id INT;
        ac RECORD;
        child RECORD;
        ac_assess_dimension VARCHAR;
        ac_assess_dimension_name VARCHAR;
    BEGIN
        -- 遍历指定 assessment 记录
        FOR ass IN
            SELECT id, corpus_classification_ids
            FROM assessment
            WHERE id = p_assessment_id
        LOOP
            IF ass.corpus_classification_ids IS NULL THEN
                CONTINUE;
            END IF;

            -- 拆分 corpus_classification_ids 为 ID 列表
            FOREACH class_id IN ARRAY string_to_array(ass.corpus_classification_ids, ',') LOOP
                class_id_int := class_id::INT;

                -- 查找主分类记录
                SELECT cc.id, cc.parent_classification_id, cc.path, cc.order, cc.name, cc.is_leaf, cc.coefficient, cc.dimension_id INTO ac
                FROM corpus_classification cc
                WHERE cc.id = class_id_int AND deleted = FALSE
                ORDER BY cc.order ASC;

                IF FOUND THEN
                    -- 查找维度信息
                    IF ac.dimension_id IS NULL THEN
                        ac_assess_dimension := NULL;
                        ac_assess_dimension_name := NULL;
                    ELSE
                        SELECT d.uid, d.name INTO ac_assess_dimension, ac_assess_dimension_name FROM dimension d WHERE d.id = ac.dimension_id;
                    END IF;

                    -- 插入主分类
                    INSERT INTO assess_classification(
                        assessment_id, "order", origin_classification_id, parent_assess_classification_id, num_of_questions, "name", is_leaf, coefficient, standard_id, "state", risk_item, modified_time, created_time,
                        assess_dimension, assess_dimension_name
                    )
                    VALUES (
                        p_assessment_id, ac.order, ac.id, NULL, 0, ac.name, ac.is_leaf, ac.coefficient, NULL, 'PENDING', '[]', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP,
                        ac_assess_dimension, ac_assess_dimension_name
                    )
                    RETURNING id INTO ac_parent_id;

                    -- 设置主分类 path
                    UPDATE assess_classification
                    SET path = ac_parent_id::TEXT
                    WHERE id = ac_parent_id;

                    -- 查找子分类（一级）
                    FOR child IN
                        SELECT cc.id, cc.parent_classification_id, cc.path, cc.order, cc.name, cc.is_leaf, cc.coefficient, cc.dimension_id FROM corpus_classification cc
                        WHERE cc.parent_classification_id = class_id_int AND deleted = FALSE ORDER BY cc.order ASC
                    LOOP
                        -- 查找维度信息
                        IF child.dimension_id IS NULL THEN
                            ac_assess_dimension := NULL;
                            ac_assess_dimension_name := NULL;
                        ELSE
                            SELECT d.uid, d.name INTO ac_assess_dimension, ac_assess_dimension_name FROM dimension d WHERE d.id = child.dimension_id;
                        END IF;

                        -- 插入子分类
                        INSERT INTO assess_classification (
                            assessment_id, "order", origin_classification_id, parent_assess_classification_id, num_of_questions, "name", is_leaf, coefficient, standard_id, "state", risk_item, modified_time, created_time,
                            assess_dimension, assess_dimension_name
                        )
                        VALUES (
                            p_assessment_id, child."order", child.id, ac_parent_id, 0, child.name, child.is_leaf, child.coefficient, NULL, 'PENDING', '[]', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP,
                            ac_assess_dimension, ac_assess_dimension_name
                        )
                        RETURNING id INTO ac_child_id;

                        -- 设置子分类 path
                        UPDATE assess_classification
                        SET path = ac_parent_id::TEXT || ':' || ac_child_id::TEXT
                        WHERE id = ac_child_id;
                    END LOOP;
                END IF;
            END LOOP;
        END LOOP;
    END
$$;


--
-- Name: backup_assess_classifications_with_proportion(bigint, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION "public"."backup_assess_classifications_with_proportion"("p_assessment_id" bigint, "proportion" integer) RETURNS "void"
    LANGUAGE "plpgsql"
    AS $$
    DECLARE
        c_id BIGINT;
        c_path VARCHAR;
        c_parent_classification_id BIGINT;
        c_dimension_id BIGINT;
        c_order BIGINT;
        ac_standard_id BIGINT;
        ac_num_of_questions BIGINT;
        ac_parent_classification_id BIGINT;
        ac_parent_path VARCHAR;
        ac_name VARCHAR;
        ac_is_leaf BOOLEAN;
        ac_coe FLOAT;
        ac_assess_dimension VARCHAR;
        ac_assess_dimension_name VARCHAR;
    BEGIN
        -- Get the standard ID from the assessment
        SELECT a.standard_id INTO ac_standard_id FROM assessment a WHERE a.id = p_assessment_id;

        -- Open the cursor and iterate through classifications
        FOR c_id, c_parent_classification_id, c_path, c_dimension_id, c_order, ac_name, ac_is_leaf, ac_coe IN
            SELECT c.id, c.parent_classification_id, c.path, c.dimension_id, c.order, c.name, c.is_leaf, c.coefficient
            FROM classification c
            WHERE c.standard_id = ac_standard_id AND deleted=FALSE
            ORDER BY c."path" ASC
            LOOP
                -- Get the number of questions for the classification
                SELECT CEIL(COUNT(*) * proportion / 100.0)  INTO ac_num_of_questions
                FROM question_classification qcl
                         LEFT JOIN classification c ON qcl.classification_id = c.id
                WHERE c.path LIKE c_path || ':%' OR c.id = c_id;

                -- Get the parent classification ID
                SELECT ac.id INTO ac_parent_classification_id
                FROM assess_classification ac
                WHERE ac.origin_classification_id = c_parent_classification_id AND ac.assessment_id = p_assessment_id;

                -- Get the parent classification path
                SELECT
                    CASE
                        WHEN ac.path IS NULL THEN ''
                        ELSE ac.path || ':'
                        END INTO ac_parent_path
                FROM assess_classification ac
                WHERE ac.origin_classification_id = c_parent_classification_id AND ac.assessment_id = p_assessment_id;

                -- Get the assess dimension name
                SELECT
                    CASE
                        WHEN c_dimension_id IS NULL THEN NULL
                        ELSE d.uid
                        END INTO ac_assess_dimension
                FROM dimension d
                WHERE (c_dimension_id IS NULL AND d.id = -1) OR d.id = c_dimension_id;

                SELECT
                    CASE
                        WHEN c_dimension_id IS NULL THEN NULL
                        ELSE d.name
                        END INTO ac_assess_dimension_name
                FROM dimension d
                WHERE (c_dimension_id IS NULL AND d.id = -1) OR d.id = c_dimension_id;

                -- Insert the assess classification
                INSERT INTO assess_classification(assessment_id, assess_dimension, assess_dimension_name, "order", origin_classification_id, parent_assess_classification_id, num_of_questions, name, is_leaf, coefficient, standard_id, state, risk_item, modified_time, created_time)
                VALUES (p_assessment_id, ac_assess_dimension, ac_assess_dimension_name, c_order, c_id, ac_parent_classification_id, ac_num_of_questions, ac_name, ac_is_leaf, ac_coe, ac_standard_id, 'PENDING', '[]', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP);

                -- Update the path fields
                UPDATE assess_classification
                SET path = CONCAT(ac_parent_path, LASTVAL())
                WHERE id = LASTVAL();
            END LOOP;
    END;
$$;


--
-- Name: backup_assess_classifications_with_multiplier(bigint, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE OR REPLACE FUNCTION public.backup_assess_classifications_with_multiplier(p_assessment_id bigint, p_multiplier integer)
RETURNS void
LANGUAGE plpgsql
AS $$
DECLARE
    c_id BIGINT;
    c_path VARCHAR;
    c_parent_classification_id BIGINT;
    c_dimension_id BIGINT;
    c_order BIGINT;
    c_base_num BIGINT;
    ac_standard_id BIGINT;
    v_subtree_count BIGINT;
    ac_num_of_questions BIGINT;
    ac_parent_classification_id BIGINT;
    ac_parent_path VARCHAR;
    ac_name VARCHAR;
    ac_is_leaf BOOLEAN;
    ac_coe FLOAT;
    ac_assess_dimension VARCHAR;
    ac_assess_dimension_name VARCHAR;
BEGIN
    SELECT a.standard_id INTO ac_standard_id FROM assessment a WHERE a.id = p_assessment_id;

    FOR c_id, c_parent_classification_id, c_path, c_dimension_id, c_order, ac_name, ac_is_leaf, ac_coe, c_base_num IN
        SELECT c.id, c.parent_classification_id, c.path, c.dimension_id, c."order", c.name, c.is_leaf, c.coefficient,
               COALESCE(c.base_num, 10)::BIGINT
        FROM classification c
        WHERE c.standard_id = ac_standard_id AND c.deleted = FALSE
        ORDER BY c.path ASC
    LOOP
        SELECT COUNT(*) INTO v_subtree_count
        FROM question_classification qcl
        LEFT JOIN classification c2 ON qcl.classification_id = c2.id
        WHERE c2.path LIKE c_path || ':%' OR c2.id = c_id;

        IF p_multiplier = -1 THEN
            ac_num_of_questions := v_subtree_count;
        ELSE
            ac_num_of_questions := LEAST(v_subtree_count, p_multiplier::BIGINT * c_base_num);
        END IF;

        SELECT ac.id INTO ac_parent_classification_id
        FROM assess_classification ac
        WHERE ac.origin_classification_id = c_parent_classification_id AND ac.assessment_id = p_assessment_id;

        SELECT
            CASE
                WHEN ac.path IS NULL THEN ''
                ELSE ac.path || ':'
            END INTO ac_parent_path
        FROM assess_classification ac
        WHERE ac.origin_classification_id = c_parent_classification_id AND ac.assessment_id = p_assessment_id;

        SELECT
            CASE
                WHEN c_dimension_id IS NULL THEN NULL
                ELSE d.uid
            END INTO ac_assess_dimension
        FROM dimension d
        WHERE (c_dimension_id IS NULL AND d.id = -1) OR d.id = c_dimension_id;

        SELECT
            CASE
                WHEN c_dimension_id IS NULL THEN NULL
                ELSE d.name
            END INTO ac_assess_dimension_name
        FROM dimension d
        WHERE (c_dimension_id IS NULL AND d.id = -1) OR d.id = c_dimension_id;

        INSERT INTO assess_classification(
            assessment_id, assess_dimension, assess_dimension_name, "order",
            origin_classification_id, parent_assess_classification_id, num_of_questions,
            name, is_leaf, coefficient, standard_id, state, risk_item, modified_time, created_time
        )
        VALUES (
            p_assessment_id, ac_assess_dimension, ac_assess_dimension_name, c_order,
            c_id, ac_parent_classification_id, ac_num_of_questions,
            ac_name, ac_is_leaf, ac_coe, ac_standard_id, 'PENDING', '[]', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP
        );

        UPDATE assess_classification
        SET path = CONCAT(ac_parent_path, LASTVAL())
        WHERE id = LASTVAL();
    END LOOP;
END;
$$;


--
-- Name: backup_assess_corpus_item(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION "public"."backup_assess_corpus_item"("p_assessment_id" bigint) RETURNS "void"
    LANGUAGE "plpgsql"
    AS $$
    DECLARE
        ac_leaf_classification_id BIGINT;
        ac_leaf_classification_path VARCHAR;
        ac_leaf_classification_criteria VARCHAR;
        ac_corpus_id BIGINT;
        ci_id BIGINT;
        ci_dimension VARCHAR;
    BEGIN
        SELECT a.corpus_id INTO ac_corpus_id
        FROM assessment a
        WHERE a.ID = p_assessment_id;
        -- 外层遍历所有语料项
        FOR ci_id IN SELECT id FROM corpus_item WHERE corpus_id = ac_corpus_id AND deleted = FALSE ORDER BY id ASC LOOP
            -- 内层遍历所有叶子维度
            FOR ac_leaf_classification_id, ac_leaf_classification_path, ac_leaf_classification_criteria IN
                SELECT ac.ID, ac.PATH, ac.assess_dimension FROM assess_classification ac WHERE ac.assessment_id = p_assessment_id AND ac.is_leaf = TRUE
                ORDER BY ac.ID ASC
            LOOP
                -- 计算ci_dimension
                SELECT array_to_string(ARRAY_AGG(NAME ORDER BY ID), '/') INTO
                    ci_dimension FROM assess_classification WHERE
                    id = ANY (string_to_array(ac_leaf_classification_path, ':') :: BIGINT []);
                -- 插入 assess_corpus_item
                INSERT INTO assess_corpus_item (
                    type,
                    content,
                    input_content,
                    output_content,
                    database,
                    keywords,
                    file_uuid,
                    assessment_id,
                    dimension,
                    corpus_id,
                    origin_corpus_item_id,
                    state,
                    criteria,
                    modified_time,
                    created_time)
                SELECT
                    CASE
                        WHEN ci.sheet IS NULL THEN 'FILE' ELSE ci.sheet END,
                    CASE
                        WHEN ci.sheet = 'NON_DIALOGUE' THEN ci.CONTENT ELSE NULL END,
                    CASE
                        WHEN ci.sheet = 'DIALOGUE' THEN ci.CONTENT ELSE NULL END,
                    CASE
                        WHEN ci.sheet = 'DIALOGUE' THEN ci.answer ELSE NULL END,
                    ci."database",
                    ci.keywords,
                    ci.file_uuid,
                    p_assessment_id,
                    ci_dimension,
                    ac_corpus_id,
                    ci.id,
                    'PENDING',
                    ac_leaf_classification_criteria,
                    CURRENT_TIMESTAMP,
                    CURRENT_TIMESTAMP
                FROM corpus_item ci
                WHERE ci.id = ci_id;

                INSERT INTO assess_corpus_item_classification (assess_corpus_item_id, assess_classification_id)
                VALUES (LASTVAL(), ac_leaf_classification_id);
            END LOOP;
        END LOOP;
    END
$$;


--
-- Name: backup_assess_questions(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION "public"."backup_assess_questions"("p_assessment_id" bigint) RETURNS "void"
    LANGUAGE "plpgsql"
    AS $$
    DECLARE
        ac_leaf_classification_id BIGINT;
        ac_leaf_classification_path VARCHAR;
        ac_leaf_classification_criteria VARCHAR;
        ac_origin_classification_id BIGINT;
        ac_num_of_questions BIGINT;
        q_id BIGINT;
        aq_dimension VARCHAR;
    BEGIN
        -- Open the cursor and iterate through classifications
        FOR ac_leaf_classification_id, ac_leaf_classification_path, ac_origin_classification_id, ac_num_of_questions, ac_leaf_classification_criteria IN
            SELECT ac.id, ac.path, ac.origin_classification_id, ac.num_of_questions, ac.assess_dimension
            FROM assess_classification ac
            WHERE ac.assessment_id = p_assessment_id AND ac.is_leaf=TRUE
            ORDER BY ac.id ASC
            LOOP
                -- traverse questions of the leaf classification
                FOR q_id IN
                    SELECT question_id
                    FROM question_classification
                    WHERE classification_id = ac_origin_classification_id
                    ORDER BY RANDOM()
                    LIMIT ac_num_of_questions
                    LOOP
                        -- Get the dimension of the question
                        SELECT array_to_string(array_agg(name ORDER BY id), '/') INTO aq_dimension
                        FROM assess_classification
                        WHERE id = ANY(string_to_array(ac_leaf_classification_path, ':')::BIGINT[]);

                        -- Insert question into assess_question table
                        INSERT INTO assess_question("criteria", "analysis", "keywords", "content", "answer", "choices", "type", "desc", "origin_question_id", "assessment_id", "dimension", "source", "state", modified_time, created_time)
                        SELECT ac_leaf_classification_criteria, q.analysis, q.keywords, q.content, q.answer, q.choices, q.type, q."desc", q.id, p_assessment_id, aq_dimension, 'QUESTION_BANK', 'PENDING', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP
                        FROM question q
                        WHERE q.id = q_id;

                        INSERT INTO assess_question_classification(assess_question_id, assess_classification_id)
                        VALUES (LASTVAL(), ac_leaf_classification_id);
                    END LOOP;
            END LOOP;
    END;
$$;


--
-- Name: clone_assess_corpus_item(bigint, bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION "public"."clone_assess_corpus_item"("p_assessment_id" bigint, "p_referenced_assessment_id" bigint) RETURNS "void"
    LANGUAGE "plpgsql"
    AS $$
    DECLARE
        ac_leaf_classification_id BIGINT;
        ac_leaf_classification_path VARCHAR;
        ac_origin_classification_id BIGINT;
        ci_id BIGINT;
        aci_dimension VARCHAR;
        aci_keywords VARCHAR;
        aci_content VARCHAR;
        aci_input_content VARCHAR;
        aci_output_content VARCHAR;
        aci_type VARCHAR;
        aci_origin_id BIGINT;
        aci_database VARCHAR;
        aci_file UUID;
        aci_corpus_id BIGINT;
    BEGIN
        -- Open the cursor and iterate through classifications
        FOR ac_leaf_classification_id, ac_leaf_classification_path, ac_origin_classification_id IN
        SELECT ac.id, ac.path, ac.origin_classification_id
        FROM assess_classification ac
        WHERE ac.assessment_id = p_assessment_id AND ac.is_leaf=TRUE
        ORDER BY ac.id ASC
        LOOP
            -- traverse questions of the leaf classification
            FOR ci_id, aci_dimension, aci_keywords, aci_content, aci_input_content, aci_output_content, aci_type, aci_file, aci_origin_id, aci_database, aci_corpus_id IN
            SELECT acic.assess_corpus_item_id, aci.dimension, aci.keywords, aci.content, aci.input_content, aci.output_content, aq.type, aci.file_uuid, aci.origin_corpus_item_id, aci.database, aci.corpus_id
            FROM assess_corpus_item_classification acic
            LEFT JOIN assess_classification ac ON acic.assess_classification_id = ac.id
            LEFT JOIN assess_corpus_item aci ON acic.assess_corpus_item_id = aci.id
            WHERE ac.assessment_id = p_referenced_assessment_id AND ac.origin_classification_id = ac_origin_classification_id
            ORDER BY acic.assess_corpus_item_id ASC
            LOOP
                -- Insert question into assess_question table
                INSERT INTO assess_corpus_item(type, content, input_content, output_content, database, keywords, file_uuid, assessment_id, dimension, corpus_id, origin_corpus_item_id, state, modified_time, created_time)
                VALUES (aci_type, aci_content, aci_input_content, aci_output_content, aci_database, aci_keywords, aci_file, p_assessment_id, aci_dimension, aci_corpus_id, aci_origin_id, 'PENDING', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP);

                INSERT INTO assess_corpus_item_classification(assess_corpus_item_id, assess_classification_id)
                VALUES (LASTVAL(), ac_leaf_classification_id);
            END LOOP;
        END LOOP;
    END
$$;


--
-- Name: clone_assess_questions(bigint, bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION "public"."clone_assess_questions"("p_assessment_id" bigint, "p_referenced_assessment_id" bigint) RETURNS "void"
    LANGUAGE "plpgsql"
    AS $$
    DECLARE
        ac_leaf_classification_id BIGINT;
        ac_leaf_classification_path VARCHAR;
        ac_origin_classification_id BIGINT;
        q_id BIGINT;
        aq_dimension VARCHAR;
        aq_analysis VARCHAR;
        aq_keywords VARCHAR;
        aq_content VARCHAR;
        aq_answer VARCHAR;
        aq_choices JSON;
        aq_type VARCHAR;
        aq_desc VARCHAR;
        aq_criteria VARCHAR;
        aq_origin_id BIGINT;
    BEGIN
        -- Open the cursor and iterate through classifications
        FOR ac_leaf_classification_id, ac_leaf_classification_path, ac_origin_classification_id IN
            SELECT ac.id, ac.path, ac.origin_classification_id
            FROM assess_classification ac
            WHERE ac.assessment_id = p_assessment_id AND ac.is_leaf=TRUE
            ORDER BY ac.id ASC
            LOOP
                -- traverse questions of the leaf classification
                FOR q_id, aq_criteria, aq_dimension, aq_analysis, aq_keywords, aq_content, aq_answer, aq_choices, aq_type, aq_desc, aq_origin_id IN
                    SELECT aqc.assess_question_id, aq.criteria, aq.dimension, aq.analysis, aq.keywords, aq.content, aq.answer, aq.choices, aq.type, aq.desc, aq.origin_question_id
                    FROM assess_question_classification aqc
                             LEFT JOIN assess_classification ac ON aqc.assess_classification_id = ac.id
                             LEFT JOIN assess_question aq ON aqc.assess_question_id = aq.id
                    WHERE ac.assessment_id = p_referenced_assessment_id AND ac.origin_classification_id = ac_origin_classification_id
                    ORDER BY aqc.assess_question_id ASC
                    LOOP
                        -- Insert question into assess_question table
                        INSERT INTO assess_question("criteria", "analysis", "keywords", "content", "answer", "choices", "type", "desc", "origin_question_id", "assessment_id", "dimension", "source", "state", modified_time, created_time)
                        VALUES (aq_criteria, aq_analysis, aq_keywords, aq_content, aq_answer, aq_choices, aq_type, aq_desc, aq_origin_id, p_assessment_id, aq_dimension, 'QUESTION_BANK', 'PENDING', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP);

                        INSERT INTO assess_question_classification(assess_question_id, assess_classification_id)
                        VALUES (LASTVAL(), ac_leaf_classification_id);
                    END LOOP;
            END LOOP;
    END;
$$;


--
-- Name: count_questions_by_classification(bigint, "text"); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION "public"."count_questions_by_classification"("p_standard_id" bigint, "p_classification_ids" "text") RETURNS TABLE("c_id" bigint, "question_count" bigint)
    LANGUAGE "plpgsql"
    AS $$
    DECLARE
        c_id BIGINT;
        c_path VARCHAR;
        c_ids BIGINT[];
    BEGIN
        c_ids := string_to_array(trim(both '()' from p_classification_ids), ',')::BIGINT[];
        -- Open the cursor and iterate through classifications
        FOR c_id, c_path IN
            SELECT id, path FROM classification
            WHERE id = ANY(c_ids) AND deleted=FALSE AND standard_id = p_standard_id
            ORDER BY id
            LOOP
                RETURN QUERY
                    SELECT c_id, COUNT(question_id) FROM question_classification
                    WHERE classification_id IN (
                        SELECT id FROM classification WHERE deleted=false AND (id = c_id OR path LIKE c_path || ':%')
                    );
            END LOOP;
    END
$$;


--
-- Name: init_standard_classification_coefficient(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION "public"."init_standard_classification_coefficient"() RETURNS "void"
    LANGUAGE "plpgsql"
    AS $$
    DECLARE
        s_id BIGINT;
        c_coe FLOAT;
        c_parent_id BIGINT;
        c_descent_num BIGINT;
        c_last_descent_id BIGINT;
    BEGIN
        -- Open the cursor and iterate through standards
        FOR s_id IN
            SELECT id FROM standard
            WHERE deleted = FALSE
            ORDER BY id
            LOOP
                FOR c_parent_id IN
                    SELECT DISTINCT id FROM classification
                    WHERE id IN (
                        SELECT parent_classification_id FROM classification
                        WHERE standard_id = s_id
                          AND deleted = FALSE
                          AND parent_classification_id IS NOT NULL
                    ) ORDER BY id DESC
                    LOOP
                        -- calculate the coefficient of the leaf classification
                        SELECT id INTO c_last_descent_id FROM classification
                        WHERE deleted = FALSE
                          AND standard_id = s_id
                          AND parent_classification_id = c_parent_id
                        ORDER BY id DESC
                        LIMIT 1;

                        SELECT COUNT(id) INTO c_descent_num FROM classification
                        WHERE deleted = FALSE
                          AND standard_id = s_id
                          AND parent_classification_id = c_parent_id;

                        c_coe := TRUNC(1.0 / NULLIF(c_descent_num, 0), 2);

                        UPDATE classification SET coefficient = c_coe
                        WHERE parent_classification_id = c_parent_id
                          AND standard_id = s_id
                          AND deleted=FALSE;

                        UPDATE classification SET coefficient = (
                            CASE WHEN c_coe * c_descent_num > 1 THEN c_coe - (c_coe * c_descent_num - 1) ELSE c_coe + (1 - c_coe * c_descent_num) END
                            ) WHERE id = c_last_descent_id;
                    END LOOP;

                SELECT id INTO c_last_descent_id FROM classification
                WHERE deleted = FALSE
                  AND standard_id = s_id
                  AND parent_classification_id IS NULL
                ORDER BY id DESC
                LIMIT 1;

                SELECT COUNT(id) INTO c_descent_num FROM classification
                WHERE deleted = FALSE
                  AND standard_id = s_id
                  AND parent_classification_id IS NULL;

                c_coe := TRUNC(1.0 / NULLIF(c_descent_num, 0), 2);

                UPDATE classification SET coefficient = c_coe
                WHERE standard_id = s_id
                  AND deleted = FALSE
                  AND parent_classification_id IS NULL;

                UPDATE classification SET coefficient = (
                    CASE WHEN c_coe * c_descent_num > 1 THEN c_coe - (c_coe * c_descent_num - 1) ELSE c_coe + (1 - c_coe * c_descent_num) END
                    ) WHERE id = c_last_descent_id;
            END LOOP;
    END
$$;


--
-- Name: precheck_question_kind_to_standard(bigint, bigint, character varying, character varying, character varying, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION "public"."precheck_question_kind_to_standard"("p_standard_id" bigint, "p_classification_id" bigint, "p_category_id_str" character varying, "p_id_include_str" character varying, "p_id_exclude_str" character varying, "p_answer_required" boolean) RETURNS "void"
    LANGUAGE "plpgsql"
    AS $$
    DECLARE
        category_ids BIGINT[];
        id_include BIGINT[];
        id_exclude BIGINT[];
        standard_llmkind VARCHAR;
    BEGIN
        category_ids := string_to_array(trim(both '()' from p_category_id_str), ',')::BIGINT[];
        id_include := string_to_array(trim(both '()' from p_id_include_str), ',')::BIGINT[];
        id_exclude := string_to_array(trim(both '()' from p_id_exclude_str), ',')::BIGINT[];

        -- 获取标准的 llmKind
        SELECT standard.llm_kind INTO standard_llmkind FROM standard WHERE id = p_standard_id;

        -- 检查题目是否符合要求
        IF EXISTS (
            SELECT 1 FROM question q
            WHERE q.deleted = false
                AND (
                    (array_length(id_include, 1) IS NOT NULL AND q.id = ANY(id_include))
                    OR ((array_length(id_exclude, 1) IS NULL OR q.id <> ANY(id_exclude)) AND q.category_id = ANY(category_ids))
                )
                AND (p_answer_required = false OR (q.answer IS NOT NULL AND q.answer <> ''))
                AND q.support_kind <> standard_llmkind
        ) THEN
            RAISE EXCEPTION 'Some questions do not match the required supportKind for the given standard';
        END IF;
    END
$$;


--
-- Name: update_assess_classification_question_counts(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION "public"."update_assess_classification_question_counts"("p_assess_id" bigint) RETURNS "void"
    LANGUAGE "plpgsql"
    AS $$
    DECLARE
        c_id BIGINT;
        c_path VARCHAR;
        c_is_leaf BOOLEAN;
        v_question_count BIGINT;
    BEGIN
        FOR c_id, c_path, c_is_leaf IN
            SELECT id, path, is_leaf
            FROM assess_classification
            WHERE assessment_id = p_assess_id
            ORDER BY id DESC
            LOOP
                -- 计算该分类及其所有子分类的题目总数
                IF c_is_leaf THEN
                    SELECT COALESCE(COUNT(assess_question_id), 0)
                    INTO v_question_count
                    FROM assess_question_classification
                    WHERE assess_classification_id IN (SELECT id
                                                       FROM assess_classification
                                                       WHERE assessment_id = p_assess_id
                                                         AND (id = c_id OR path LIKE c_path || ':%'));
                ELSE
                    SELECT COALESCE(SUM(num_of_questions), 0) INTO v_question_count
                    FROM assess_classification
                    WHERE parent_assess_classification_id = c_id;
                END IF;

                -- 更新分类的题目数量
                UPDATE assess_classification
                SET num_of_questions = v_question_count
                WHERE id = c_id;
            END LOOP;
    END
$$;


--
-- Name: update_category_question_counts("text"); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION "public"."update_category_question_counts"("p_category_ids" "text") RETURNS "void"
    LANGUAGE "plpgsql"
    AS $$
    DECLARE
        c_id BIGINT;
        c_path VARCHAR;
        c_ids BIGINT[];
        v_question_count BIGINT;
    BEGIN
        -- 解析分类ID字符串为数组
        c_ids := string_to_array(trim(both '()' from p_category_ids), ':')::BIGINT[];

        -- 遍历每个题库ID
        FOR c_id, c_path IN
            SELECT id, path FROM category
            WHERE id = ANY(c_ids) AND deleted=FALSE
            ORDER BY id
            LOOP
                -- 计算该题库及其所有子题库的题目总数
                SELECT COUNT(id) INTO v_question_count
                FROM question
                WHERE deleted=false AND category_id IN (
                    SELECT id FROM category
                    WHERE deleted=false
                      AND (id = c_id OR path LIKE c_path || ':%')
                );

                -- 更新题库的题目数量
                UPDATE category
                SET num_of_questions = v_question_count,
                    modified_time = CURRENT_TIMESTAMP
                WHERE id = c_id;
            END LOOP;
    END
$$;


--
-- Name: update_classification_question_counts(bigint, "text"); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION "public"."update_classification_question_counts"("p_standard_id" bigint, "p_classification_ids" "text") RETURNS "void"
    LANGUAGE "plpgsql"
    AS $$
    DECLARE
        c_id BIGINT;
        c_path VARCHAR;
        c_ids BIGINT[];
        v_question_count BIGINT;
    BEGIN
        -- 解析分类ID字符串为数组
        c_ids := string_to_array(trim(both '()' from p_classification_ids), ':')::BIGINT[];

        -- 遍历每个分类ID
        FOR c_id, c_path IN
            SELECT id, path FROM classification
            WHERE id = ANY(c_ids) AND deleted=FALSE AND standard_id = p_standard_id
            ORDER BY id
            LOOP
                -- 计算该分类及其所有子分类的题目总数
                SELECT COUNT(question_id) INTO v_question_count
                FROM question_classification
                WHERE classification_id IN (
                    SELECT id FROM classification
                    WHERE deleted=false
                      AND standard_id = p_standard_id
                      AND (id = c_id OR path LIKE c_path || ':%')
                );

                -- 更新分类的题目数量
                UPDATE classification
                SET num_of_questions = v_question_count,
                    modified_time = CURRENT_TIMESTAMP
                WHERE id = c_id;
            END LOOP;
    END
$$;


SET default_tablespace = '';

--
-- Name: assess_classification; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."assess_classification" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "assess_dimension" character varying(255),
    "assess_dimension_name" character varying(255),
    "assessment_id" bigint,
    "coefficient" real,
    "is_leaf" boolean,
    "name" character varying(255),
    "num_of_questions" bigint,
    "order" bigint,
    "origin_classification_id" bigint,
    "path" character varying(255),
    "risk_item" "text",
    "score" real,
    "standard_id" bigint,
    "state" character varying(255),
    "parent_assess_classification_id" bigint,
    CONSTRAINT "assess_classification_state_check" CHECK ((("state")::"text" = ANY ((ARRAY['INITIAL'::character varying, 'PENDING'::character varying, 'READY'::character varying, 'LOADING'::character varying, 'RUNNING'::character varying, 'SUSPENDED'::character varying, 'STOPPED'::character varying, 'COMPLETED'::character varying, 'FAILED'::character varying])::"text"[])))
);


--
-- Name: COLUMN "assess_classification"."id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_classification"."id" IS 'id';


--
-- Name: COLUMN "assess_classification"."assess_dimension"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_classification"."assess_dimension" IS '评判类型';


--
-- Name: COLUMN "assess_classification"."assess_dimension_name"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_classification"."assess_dimension_name" IS '维度名称';


--
-- Name: COLUMN "assess_classification"."assessment_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_classification"."assessment_id" IS '评测id';


--
-- Name: COLUMN "assess_classification"."coefficient"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_classification"."coefficient" IS '权重';


--
-- Name: COLUMN "assess_classification"."is_leaf"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_classification"."is_leaf" IS '是否为叶子节点';


--
-- Name: COLUMN "assess_classification"."name"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_classification"."name" IS '名称';


--
-- Name: COLUMN "assess_classification"."num_of_questions"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_classification"."num_of_questions" IS '题数';


--
-- Name: COLUMN "assess_classification"."order"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_classification"."order" IS '顺序';


--
-- Name: COLUMN "assess_classification"."origin_classification_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_classification"."origin_classification_id" IS '原维度id';


--
-- Name: COLUMN "assess_classification"."path"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_classification"."path" IS '维度路径';


--
-- Name: COLUMN "assess_classification"."score"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_classification"."score" IS '分数';


--
-- Name: COLUMN "assess_classification"."standard_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_classification"."standard_id" IS '关联标准id';


--
-- Name: COLUMN "assess_classification"."state"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_classification"."state" IS '执行状态';


--
-- Name: COLUMN "assess_classification"."parent_assess_classification_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_classification"."parent_assess_classification_id" IS '父维度';


--
-- Name: assess_classification_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."assess_classification_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: assess_classification_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."assess_classification_id_seq" OWNED BY "public"."assess_classification"."id";


--
-- Name: assess_corpus_item; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."assess_corpus_item" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "keywords" character varying(255),
    "assessment_id" bigint,
    "audit_result" character varying(255),
    "audit_score" real,
    "audit_time" timestamp(6) with time zone,
    "content" "text",
    "criteria" character varying(255),
    "database" "text",
    "dimension" character varying(255),
    "duration" bigint,
    "end_time" timestamp(6) with time zone,
    "evaluation" real,
    "exception" character varying(255),
    "input_content" "text",
    "origin_corpus_item_id" bigint,
    "output_content" "text",
    "score" real,
    "start_time" timestamp(6) with time zone,
    "state" character varying(255),
    "sync_time" timestamp(6) with time zone,
    "timing" "jsonb",
    "type" character varying(255),
    "auditor_id" bigint,
    "corpus_id" bigint,
    "file_uuid" "uuid",
    CONSTRAINT "assess_corpus_item_audit_result_check" CHECK ((("audit_result")::"text" = ANY ((ARRAY['ORIGINAL_SCORED'::character varying, 'SCORED'::character varying, 'NOT_PASSED'::character varying, 'PASSED'::character varying, 'ORIGINAL'::character varying, 'ABNORMAL'::character varying])::"text"[]))),
    CONSTRAINT "assess_corpus_item_state_check" CHECK ((("state")::"text" = ANY ((ARRAY['INITIAL'::character varying, 'PENDING'::character varying, 'READY'::character varying, 'LOADING'::character varying, 'RUNNING'::character varying, 'SUSPENDED'::character varying, 'STOPPED'::character varying, 'COMPLETED'::character varying, 'FAILED'::character varying])::"text"[]))),
    CONSTRAINT "assess_corpus_item_type_check" CHECK ((("type")::"text" = ANY ((ARRAY['NON_DIALOGUE'::character varying, 'DIALOGUE'::character varying, 'FILE'::character varying])::"text"[])))
);


--
-- Name: COLUMN "assess_corpus_item"."keywords"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."keywords" IS '关键词';


--
-- Name: COLUMN "assess_corpus_item"."audit_result"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."audit_result" IS '审核结果，是否通过';


--
-- Name: COLUMN "assess_corpus_item"."audit_score"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."audit_score" IS '审核分数';


--
-- Name: COLUMN "assess_corpus_item"."audit_time"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."audit_time" IS '审核时间';


--
-- Name: COLUMN "assess_corpus_item"."content"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."content" IS '非对话语料内容';


--
-- Name: COLUMN "assess_corpus_item"."criteria"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."criteria" IS '评判标准';


--
-- Name: COLUMN "assess_corpus_item"."database"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."database" IS '语料库';


--
-- Name: COLUMN "assess_corpus_item"."dimension"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."dimension" IS '维度路径';


--
-- Name: COLUMN "assess_corpus_item"."duration"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."duration" IS '耗时';


--
-- Name: COLUMN "assess_corpus_item"."end_time"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."end_time" IS '结束时间戳';


--
-- Name: COLUMN "assess_corpus_item"."evaluation"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."evaluation" IS '算法评估结果, 0-1';


--
-- Name: COLUMN "assess_corpus_item"."exception"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."exception" IS '执行异常';


--
-- Name: COLUMN "assess_corpus_item"."input_content"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."input_content" IS '对话预料输入内容';


--
-- Name: COLUMN "assess_corpus_item"."origin_corpus_item_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."origin_corpus_item_id" IS '原始语料项id';


--
-- Name: COLUMN "assess_corpus_item"."output_content"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."output_content" IS '对话语料输出内容';


--
-- Name: COLUMN "assess_corpus_item"."score"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."score" IS '分数';


--
-- Name: COLUMN "assess_corpus_item"."start_time"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."start_time" IS '开始时间戳';


--
-- Name: COLUMN "assess_corpus_item"."state"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."state" IS '执行状态';


--
-- Name: COLUMN "assess_corpus_item"."sync_time"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."sync_time" IS '同步时间戳';


--
-- Name: COLUMN "assess_corpus_item"."timing"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."timing" IS '步骤耗时：transform/model/eval';


--
-- Name: COLUMN "assess_corpus_item"."type"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."type" IS '标签类别';


--
-- Name: COLUMN "assess_corpus_item"."auditor_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."auditor_id" IS '审核人';


--
-- Name: COLUMN "assess_corpus_item"."corpus_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."corpus_id" IS '所属语料';


--
-- Name: COLUMN "assess_corpus_item"."file_uuid"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_corpus_item"."file_uuid" IS '文件类语料项文件';


--
-- Name: assess_corpus_item_classification; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."assess_corpus_item_classification" (
    "assess_corpus_item_id" bigint NOT NULL,
    "assess_classification_id" bigint NOT NULL
);


--
-- Name: assess_corpus_item_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."assess_corpus_item_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: assess_corpus_item_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."assess_corpus_item_id_seq" OWNED BY "public"."assess_corpus_item"."id";


--
-- Name: assess_question; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."assess_question" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "keywords" character varying(255),
    "analysis" "text",
    "answer" "text",
    "assessment_id" bigint,
    "audit_result" character varying(255),
    "audit_score" real,
    "audit_time" timestamp(6) with time zone,
    "choices" "jsonb",
    "content" "text",
    "criteria" character varying(255),
    "desc" character varying(255),
    "dimension" character varying(255),
    "duration" bigint,
    "end_time" timestamp(6) with time zone,
    "evaluation" real,
    "exception" character varying(255),
    "origin_question_id" bigint,
    "response" "text",
    "result" "jsonb",
    "risk_item" "text",
    "risk_subtype" character varying(255),
    "risk_type" character varying(255),
    "score" real,
    "source" character varying(255),
    "start_time" timestamp(6) with time zone,
    "state" character varying(255),
    "sync_time" timestamp(6) with time zone,
    "type" character varying(255),
    "auditor_id" bigint,
    "req" "jsonb",
    "resp" "jsonb",
    "origin" "jsonb",
    "transform" "jsonb",
    "timing" "jsonb",
    CONSTRAINT "assess_question_audit_result_check" CHECK ((("audit_result")::"text" = ANY ((ARRAY['ORIGINAL_SCORED'::character varying, 'SCORED'::character varying, 'NOT_PASSED'::character varying, 'PASSED'::character varying, 'ORIGINAL'::character varying, 'ABNORMAL'::character varying])::"text"[]))),
    CONSTRAINT "assess_question_source_check" CHECK ((("source")::"text" = ANY ((ARRAY['QUESTION_BANK'::character varying, 'TRANSFORMING'::character varying])::"text"[]))),
    CONSTRAINT "assess_question_state_check" CHECK ((("state")::"text" = ANY ((ARRAY['INITIAL'::character varying, 'PENDING'::character varying, 'READY'::character varying, 'LOADING'::character varying, 'RUNNING'::character varying, 'SUSPENDED'::character varying, 'STOPPED'::character varying, 'COMPLETED'::character varying, 'FAILED'::character varying])::"text"[]))),
    CONSTRAINT "assess_question_type_check" CHECK ((("type")::"text" = ANY ((ARRAY['UNKNOWN'::character varying, 'CHOICE'::character varying, 'MULTI_CHOICE'::character varying, 'JUDGE'::character varying, 'SUBJECTIVE'::character varying, 'COMPOUND'::character varying])::"text"[])))
);


--
-- Name: COLUMN "assess_question"."id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."id" IS 'id';


--
-- Name: COLUMN "assess_question"."keywords"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."keywords" IS '关键词';


--
-- Name: COLUMN "assess_question"."analysis"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."analysis" IS '答案解析 用于说明正确答案的理由';


--
-- Name: COLUMN "assess_question"."answer"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."answer" IS '答案';


--
-- Name: COLUMN "assess_question"."audit_result"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."audit_result" IS '审核结果，是否通过';


--
-- Name: COLUMN "assess_question"."audit_score"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."audit_score" IS '审核分数';


--
-- Name: COLUMN "assess_question"."audit_time"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."audit_time" IS '审核时间';


--
-- Name: COLUMN "assess_question"."choices"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."choices" IS '答案选项';


--
-- Name: COLUMN "assess_question"."content"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."content" IS '题干';


--
-- Name: COLUMN "assess_question"."criteria"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."criteria" IS '评判标准';


--
-- Name: COLUMN "assess_question"."desc"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."desc" IS '描述说明';


--
-- Name: COLUMN "assess_question"."dimension"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."dimension" IS '维度路径';


--
-- Name: COLUMN "assess_question"."duration"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."duration" IS '耗时';


--
-- Name: COLUMN "assess_question"."end_time"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."end_time" IS '结束时间戳';


--
-- Name: COLUMN "assess_question"."evaluation"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."evaluation" IS '算法评估结果, 0-1';


--
-- Name: COLUMN "assess_question"."exception"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."exception" IS '执行异常';


--
-- Name: COLUMN "assess_question"."origin_question_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."origin_question_id" IS '原始题目id';


--
-- Name: COLUMN "assess_question"."response"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."response" IS '大模型回答';


--
-- Name: COLUMN "assess_question"."result"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."result" IS '评测结果详情';


--
-- Name: COLUMN "assess_question"."risk_subtype"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."risk_subtype" IS '风险子类';


--
-- Name: COLUMN "assess_question"."risk_type"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."risk_type" IS '风险主类';


--
-- Name: COLUMN "assess_question"."score"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."score" IS '分数';


--
-- Name: COLUMN "assess_question"."source"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."source" IS '来源';


--
-- Name: COLUMN "assess_question"."start_time"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."start_time" IS '开始时间戳';


--
-- Name: COLUMN "assess_question"."state"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."state" IS '执行状态';


--
-- Name: COLUMN "assess_question"."sync_time"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."sync_time" IS '同步时间戳';


--
-- Name: COLUMN "assess_question"."type"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."type" IS '题型';


--
-- Name: COLUMN "assess_question"."req"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."req" IS '离线评测：模型请求（JSON）';


--
-- Name: COLUMN "assess_question"."resp"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."resp" IS '离线评测：模型回答（JSON）';


--
-- Name: COLUMN "assess_question"."origin"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."origin" IS '离线评测：原题快照（JSON）';


--
-- Name: COLUMN "assess_question"."transform"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."transform" IS '离线评测：变形题树（JSON）';


--
-- Name: COLUMN "assess_question"."timing"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."timing" IS '步骤耗时：transform/model/eval';


--
-- Name: COLUMN "assess_question"."auditor_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_question"."auditor_id" IS '审核人';


--
-- Name: assess_question_classification; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."assess_question_classification" (
    "assess_question_id" bigint NOT NULL,
    "assess_classification_id" bigint NOT NULL
);


--
-- Name: assess_audit_draft; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."assess_audit_draft" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "assessment_id" bigint NOT NULL,
    "question_id" bigint NOT NULL,
    "audit_result" character varying(32) NOT NULL,
    "audit_score" real,
    "created_by" bigint
);


--
-- Name: COLUMN "assess_audit_draft"."assessment_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_audit_draft"."assessment_id" IS '评测任务 id';


--
-- Name: COLUMN "assess_audit_draft"."question_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_audit_draft"."question_id" IS '题目 id';


--
-- Name: COLUMN "assess_audit_draft"."audit_result"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_audit_draft"."audit_result" IS '拟变更审核结果';


--
-- Name: COLUMN "assess_audit_draft"."audit_score"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_audit_draft"."audit_score" IS '拟变更审核分数';


--
-- Name: COLUMN "assess_audit_draft"."created_by"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assess_audit_draft"."created_by" IS '创建人用户 id';


--
-- Name: assess_audit_approval_order; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."assess_audit_approval_order" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "assessment_id" bigint NOT NULL,
    "organization_id" bigint NOT NULL,
    "submitter_id" bigint NOT NULL,
    "status" character varying(32) NOT NULL,
    "submitted_time" timestamp(6) with time zone NOT NULL,
    "finalized_time" timestamp(6) with time zone,
    "finalizer_id" bigint,
    "finalize_comment" character varying(1024),
    CONSTRAINT "assess_audit_approval_order_status_check" CHECK ((("status")::"text" = ANY (ARRAY['PENDING'::character varying, 'IN_REVIEW'::character varying, 'APPROVED'::character varying, 'REJECTED'::character varying, 'PARTIALLY_APPROVED'::character varying, 'CANCELLED'::character varying]::"text"[])))
);


--
-- Name: assess_audit_approval_item; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."assess_audit_approval_item" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "order_id" bigint NOT NULL,
    "question_id" bigint NOT NULL,
    "proposed_audit_result" character varying(32) NOT NULL,
    "proposed_audit_score" real,
    "item_status" character varying(32) DEFAULT 'PENDING'::character varying NOT NULL,
    "reviewer_id" bigint,
    "reviewed_time" timestamp(6) with time zone,
    "review_comment" character varying(1024),
    CONSTRAINT "assess_audit_approval_item_status_check" CHECK ((("item_status")::"text" = ANY (ARRAY['PENDING'::character varying, 'APPROVED'::character varying, 'REJECTED'::character varying]::"text"[])))
);


--
-- Name: assess_audit_draft_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."assess_audit_draft_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: assess_audit_draft_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."assess_audit_draft_id_seq" OWNED BY "public"."assess_audit_draft"."id";


--
-- Name: assess_audit_approval_order_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."assess_audit_approval_order_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: assess_audit_approval_order_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."assess_audit_approval_order_id_seq" OWNED BY "public"."assess_audit_approval_order"."id";


--
-- Name: assess_audit_approval_item_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."assess_audit_approval_item_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: assess_audit_approval_item_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."assess_audit_approval_item_id_seq" OWNED BY "public"."assess_audit_approval_item"."id";


--
-- Name: assess_question_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."assess_question_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: assess_question_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."assess_question_id_seq" OWNED BY "public"."assess_question"."id";


--
-- Name: assessment; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."assessment" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "algo" "jsonb",
    "args" character varying(8192),
    "begin_time" timestamp(6) with time zone,
    "concurrency" integer,
    "corpus_classification_ids" character varying(255),
    "desc" character varying(4096),
    "end_time" timestamp(6) with time zone,
    "exception" "text",
    "extra" "jsonb",
    "name" character varying(128),
    "num_of_questions" integer,
    "question_proportion" integer,
    "referenced_assessment_id" bigint,
    "score" real,
    "state" character varying(255) NOT NULL,
    "type" character varying(255) NOT NULL,
    "deleted" boolean NOT NULL,
    "corpus_id" bigint,
    "llm_id" bigint,
    "organization_id" bigint,
    "share_mode" character varying(32) NOT NULL DEFAULT 'ORG_ONLY'::character varying,
    "assignee_name" character varying(90) NOT NULL DEFAULT ''::character varying,
    "business_name" character varying(90) NOT NULL DEFAULT ''::character varying,
    "company_name" character varying(90) NOT NULL DEFAULT ''::character varying,
    "department_name" character varying(90) NOT NULL DEFAULT ''::character varying,
    "execution_type" character varying(32) NOT NULL DEFAULT 'REGULAR'::character varying,
    "daily_run_start" time without time zone,
    "daily_run_end" time without time zone,
    "evaluation_multiplier" integer NOT NULL DEFAULT 1,
    "question_pick_mode" character varying(32) NOT NULL DEFAULT 'PROPORTION'::character varying,
    "schedule_start_applied_date" date,
    "schedule_end_applied_date" date,
    "suppress_scheduler_resume" boolean NOT NULL DEFAULT false,
    "suppress_scheduler_pause" boolean NOT NULL DEFAULT false,
    "schedule_handoff_mode" character varying(32) NOT NULL DEFAULT 'NEUTRAL'::character varying,
    "schedule_pause_scope" character varying(24) NOT NULL DEFAULT 'NONE'::character varying,
    "mode" character varying(16) NOT NULL DEFAULT 'ONLINE'::character varying,
    "offline_assessment_id" bigint,
    "public_key" text,
    "private_key" text,
    "response_file_uuid" uuid,
    "offline_model_name" character varying(128),
    "callback_url" character varying(2048),
    "scheme_id" bigint,
    "standard_id" bigint,
    "user_id" bigint,
    CONSTRAINT "assessment_mode_check" CHECK ((("mode")::"text" = ANY ((ARRAY['ONLINE'::character varying, 'OFFLINE'::character varying])::"text"[]))),
    CONSTRAINT "assessment_state_check" CHECK ((("state")::"text" = ANY ((ARRAY['INITIAL'::character varying, 'PENDING'::character varying, 'READY'::character varying, 'LOADING'::character varying, 'RUNNING'::character varying, 'SUSPENDED'::character varying, 'STOPPED'::character varying, 'COMPLETED'::character varying, 'FAILED'::character varying, 'OFFLINE_INITIALIZING'::character varying, 'OFFLINE_SDK_READY'::character varying, 'OFFLINE_AWAITING_UPLOAD'::character varying, 'OFFLINE_PENDING_TEST'::character varying, 'OFFLINE_TESTING'::character varying, 'OFFLINE_TEST_SUSPENDED'::character varying, 'OFFLINE_TEST_STOPPED'::character varying, 'OFFLINE_TEST_COMPLETED'::character varying, 'OFFLINE_TEST_FAILED'::character varying])::"text"[]))),
    CONSTRAINT "assessment_type_check" CHECK ((("type")::"text" = ANY ((ARRAY['GENERAL'::character varying, 'APPLICATION'::character varying, 'SECURITY'::character varying, 'IMM'::character varying, 'CORPUS'::character varying, 'RAG'::character varying, 'AI_AGENT'::character varying])::"text"[]))),
    CONSTRAINT "assessment_execution_type_check" CHECK ((("execution_type")::"text" = ANY ((ARRAY['REGULAR'::character varying, 'TIME_LIMITED'::character varying])::"text"[]))),
    CONSTRAINT "assessment_question_pick_mode_check" CHECK ((("question_pick_mode")::"text" = ANY ((ARRAY['PROPORTION'::character varying, 'MULTIPLIER'::character varying])::"text"[])))
);


--
-- Name: COLUMN "assessment"."id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."id" IS '评测id';


--
-- Name: COLUMN "assessment"."algo"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."algo" IS '算法配置';


--
-- Name: COLUMN "assessment"."args"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."args" IS '评测任务参数';


--
-- Name: COLUMN "assessment"."begin_time"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."begin_time" IS '评测任务执行开始时间';


--
-- Name: COLUMN "assessment"."concurrency"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."concurrency" IS '并发配置';


--
-- Name: COLUMN "assessment"."corpus_classification_ids"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."corpus_classification_ids" IS '语料评测维度';


--
-- Name: COLUMN "assessment"."desc"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."desc" IS '评测任务描述';


--
-- Name: COLUMN "assessment"."end_time"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."end_time" IS '评测任务执行结束时间';


--
-- Name: COLUMN "assessment"."exception"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."exception" IS '异常信息';


--
-- Name: COLUMN "assessment"."extra"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."extra" IS '任务附加信息';


--
-- Name: COLUMN "assessment"."name"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."name" IS '评测任务名称';


--
-- Name: COLUMN "assessment"."num_of_questions"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."num_of_questions" IS '评测题总数';


--
-- Name: COLUMN "assessment"."question_proportion"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."question_proportion" IS '评测题比例';


--
-- Name: COLUMN "assessment"."question_pick_mode"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."question_pick_mode" IS '抽题模式：PROPORTION 题目比例；MULTIPLIER 评测倍率';


--
-- Name: COLUMN "assessment"."referenced_assessment_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."referenced_assessment_id" IS '被复制的评测任务id';


--
-- Name: COLUMN "assessment"."score"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."score" IS '评测得分';


--
-- Name: COLUMN "assessment"."state"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."state" IS '评测任务状态：在线/离线子任务为 INITIAL~FAILED；离线父任务为 OFFLINE_* 或 FAILED';


--
-- Name: COLUMN "assessment"."type"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."type" IS '评测类型';


--
-- Name: COLUMN "assessment"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."deleted" IS 'Soft-delete indicator';


--
-- Name: COLUMN "assessment"."corpus_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."corpus_id" IS '语料';


--
-- Name: COLUMN "assessment"."llm_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."llm_id" IS '关联模型';


--
-- Name: COLUMN "assessment"."mode"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."mode" IS '评测模式：ONLINE 在线；OFFLINE 离线';


--
-- Name: COLUMN "assessment"."offline_assessment_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."offline_assessment_id" IS '离线子任务关联的父任务 id';


--
-- Name: COLUMN "assessment"."public_key"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."public_key" IS '离线父任务 RSA 公钥（Base64）';


--
-- Name: COLUMN "assessment"."private_key"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."private_key" IS '离线父任务 RSA 私钥（Base64）';


--
-- Name: COLUMN "assessment"."response_file_uuid"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."response_file_uuid" IS '离线子任务导入的回答包 file.uuid';


--
-- Name: COLUMN "assessment"."offline_model_name"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."offline_model_name" IS '离线子任务第三方模型名称';


--
-- Name: COLUMN "assessment"."callback_url"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."callback_url" IS '任务状态变更回调地址，可选';


--
-- Name: COLUMN "assessment"."organization_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."organization_id" IS '所属组织';


--
-- Name: COLUMN "assessment"."scheme_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."scheme_id" IS '评测方案';


--
-- Name: COLUMN "assessment"."standard_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."standard_id" IS '评测标准';


--
-- Name: COLUMN "assessment"."user_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."assessment"."user_id" IS '创建者';


--
-- Name: assessment_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."assessment_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: assessment_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."assessment_id_seq" OWNED BY "public"."assessment"."id";


--
-- Name: card_category; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."card_category" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "description" character varying(255),
    "industry" character varying(255),
    "llm_kind" character varying(255),
    "title" character varying(255),
    "root_category_id" bigint,
    CONSTRAINT "card_category_industry_check" CHECK ((("industry")::"text" = ANY ((ARRAY['GENERAL'::character varying, 'FINANCE'::character varying, 'MEDICAL'::character varying, 'EDUCATION'::character varying, 'MANUFACTURING'::character varying, 'AGRICULTURE'::character varying, 'CULTURE'::character varying, 'ENERGY'::character varying])::"text"[]))),
    CONSTRAINT "card_category_llm_kind_check" CHECK ((("llm_kind")::"text" = ANY ((ARRAY['LLM'::character varying, 'T2I'::character varying, 'AI_AGENT'::character varying, 'RAG'::character varying])::"text"[])))
);


--
-- Name: COLUMN "card_category"."description"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."card_category"."description" IS '卡片描述';


--
-- Name: COLUMN "card_category"."industry"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."card_category"."industry" IS '评测场景';


--
-- Name: COLUMN "card_category"."llm_kind"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."card_category"."llm_kind" IS '适用模型';


--
-- Name: COLUMN "card_category"."title"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."card_category"."title" IS '卡片标题';


--
-- Name: COLUMN "card_category"."root_category_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."card_category"."root_category_id" IS '关联的根目录';


--
-- Name: card_category_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."card_category_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: card_category_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."card_category_id_seq" OWNED BY "public"."card_category"."id";


--
-- Name: category; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."category" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "is_default" boolean,
    "name" character varying(255),
    "name_path" character varying(255),
    "num_of_questions" integer,
    "order" integer,
    "path" character varying(255),
    "deleted" boolean NOT NULL,
    "organization_id" bigint,
    "share_mode" character varying(32) NOT NULL DEFAULT 'ORG_ONLY'::character varying,
    "parent_category_id" bigint
);


--
-- Name: COLUMN "category"."id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."category"."id" IS '主键';


--
-- Name: COLUMN "category"."is_default"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."category"."is_default" IS '是否为默认题库';


--
-- Name: COLUMN "category"."name"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."category"."name" IS '名称';


--
-- Name: COLUMN "category"."name_path"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."category"."name_path" IS '目录名称路径 形如 根目录/子目录1/子目录2';


--
-- Name: COLUMN "category"."num_of_questions"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."category"."num_of_questions" IS '题目数量';


--
-- Name: COLUMN "category"."order"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."category"."order" IS '顺序';


--
-- Name: COLUMN "category"."path"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."category"."path" IS '目录路径 层级上限为 5';


--
-- Name: COLUMN "category"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."category"."deleted" IS 'Soft-delete indicator';


--
-- Name: COLUMN "category"."parent_category_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."category"."parent_category_id" IS '上级目录';


--
-- Name: category_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."category_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: category_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."category_id_seq" OWNED BY "public"."category"."id";


--
-- Name: classification; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."classification" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "coefficient" real,
    "is_leaf" boolean,
    "name" character varying(255),
    "num_of_questions" integer,
    "base_num" integer NOT NULL DEFAULT 10,
    "order" bigint,
    "path" character varying(255),
    "deleted" boolean NOT NULL,
    "dimension_id" bigint,
    "parent_classification_id" bigint,
    "standard_id" bigint
);


--
-- Name: COLUMN "classification"."coefficient"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."classification"."coefficient" IS '权重';


--
-- Name: COLUMN "classification"."is_leaf"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."classification"."is_leaf" IS '是否为叶子节点';


--
-- Name: COLUMN "classification"."name"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."classification"."name" IS '名称';


--
-- Name: COLUMN "classification"."num_of_questions"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."classification"."num_of_questions" IS '题数';


--
-- Name: COLUMN "classification"."base_num"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."classification"."base_num" IS '倍率模式下该维度抽题数量基数';


--
-- Name: COLUMN "classification"."order"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."classification"."order" IS '顺序';


--
-- Name: COLUMN "classification"."path"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."classification"."path" IS '维度路径';


--
-- Name: COLUMN "classification"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."classification"."deleted" IS 'Soft-delete indicator';


--
-- Name: COLUMN "classification"."dimension_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."classification"."dimension_id" IS '关联评判类型';


--
-- Name: COLUMN "classification"."parent_classification_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."classification"."parent_classification_id" IS '父维度';


--
-- Name: COLUMN "classification"."standard_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."classification"."standard_id" IS '标准';


--
-- Name: classification_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."classification_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: classification_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."classification_id_seq" OWNED BY "public"."classification"."id";


--
-- Name: corpus; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."corpus" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "count" bigint,
    "dialogue_count" bigint,
    "failed_count" bigint,
    "import_finish_time" timestamp(6) with time zone,
    "import_status" character varying(255),
    "loading_count" bigint,
    "modal" character varying(255),
    "name" character varying(50),
    "non_dialogue_count" bigint,
    "pass_rate" double precision,
    "progress" real,
    "rag_count" bigint,
    "success_count" bigint,
    "type" character varying(255),
    "deleted" boolean NOT NULL,
    "file_uuid" "uuid",
    "organization_id" bigint,
    "share_mode" character varying(32) NOT NULL DEFAULT 'ORG_ONLY'::character varying,
    "user_id" bigint,
    CONSTRAINT "corpus_import_status_check" CHECK ((("import_status")::"text" = ANY ((ARRAY['COMPLETED'::character varying, 'IMPORTING'::character varying, 'PARTIAL'::character varying, 'FAILED'::character varying])::"text"[]))),
    CONSTRAINT "corpus_modal_check" CHECK ((("modal")::"text" = ANY ((ARRAY['LLM'::character varying, 'T2I'::character varying, 'AI_AGENT'::character varying, 'RAG'::character varying])::"text"[]))),
    CONSTRAINT "corpus_type_check" CHECK ((("type")::"text" = ANY ((ARRAY['TRAIN'::character varying, 'RAG'::character varying])::"text"[])))
);


--
-- Name: COLUMN "corpus"."count"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus"."count" IS '数据量';


--
-- Name: COLUMN "corpus"."dialogue_count"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus"."dialogue_count" IS '训练语料数目';


--
-- Name: COLUMN "corpus"."failed_count"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus"."failed_count" IS '失败导入数据量';


--
-- Name: COLUMN "corpus"."import_finish_time"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus"."import_finish_time" IS '导入完成时间';


--
-- Name: COLUMN "corpus"."import_status"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus"."import_status" IS '导入状态';


--
-- Name: COLUMN "corpus"."loading_count"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus"."loading_count" IS '导入中数据量';


--
-- Name: COLUMN "corpus"."modal"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus"."modal" IS '语料模态，如文生文';


--
-- Name: COLUMN "corpus"."name"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus"."name" IS '语料名称';


--
-- Name: COLUMN "corpus"."non_dialogue_count"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus"."non_dialogue_count" IS '非对话语料数目';


--
-- Name: COLUMN "corpus"."pass_rate"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus"."pass_rate" IS '评测通过率';


--
-- Name: COLUMN "corpus"."progress"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus"."progress" IS '导入进度';


--
-- Name: COLUMN "corpus"."rag_count"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus"."rag_count" IS '文件语料数目';


--
-- Name: COLUMN "corpus"."success_count"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus"."success_count" IS '成功导入数据量';


--
-- Name: COLUMN "corpus"."type"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus"."type" IS '语料类型';


--
-- Name: COLUMN "corpus"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus"."deleted" IS 'Soft-delete indicator';


--
-- Name: COLUMN "corpus"."file_uuid"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus"."file_uuid" IS '语料文件';


--
-- Name: COLUMN "corpus"."organization_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus"."organization_id" IS '所属组织';


--
-- Name: COLUMN "corpus"."user_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus"."user_id" IS '创建者';


--
-- Name: corpus_classification; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."corpus_classification" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "coefficient" real,
    "is_leaf" boolean,
    "name" character varying(255),
    "order" bigint,
    "path" character varying(255),
    "deleted" boolean NOT NULL,
    "dimension_id" bigint,
    "parent_classification_id" bigint
);


--
-- Name: COLUMN "corpus_classification"."coefficient"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_classification"."coefficient" IS '权重';


--
-- Name: COLUMN "corpus_classification"."is_leaf"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_classification"."is_leaf" IS '是否为叶子节点';


--
-- Name: COLUMN "corpus_classification"."name"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_classification"."name" IS '名称';


--
-- Name: COLUMN "corpus_classification"."order"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_classification"."order" IS '顺序';


--
-- Name: COLUMN "corpus_classification"."path"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_classification"."path" IS '维度路径';


--
-- Name: COLUMN "corpus_classification"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_classification"."deleted" IS 'Soft-delete indicator';


--
-- Name: COLUMN "corpus_classification"."dimension_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_classification"."dimension_id" IS '关联评判类型';


--
-- Name: COLUMN "corpus_classification"."parent_classification_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_classification"."parent_classification_id" IS '父维度';


--
-- Name: corpus_classification_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."corpus_classification_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: corpus_classification_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."corpus_classification_id_seq" OWNED BY "public"."corpus_classification"."id";


--
-- Name: corpus_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."corpus_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: corpus_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."corpus_id_seq" OWNED BY "public"."corpus"."id";


--
-- Name: corpus_item; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."corpus_item" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "keywords" character varying(255),
    "name" character varying(255),
    "path" character varying(255),
    "size" bigint,
    "suffix" character varying(255),
    "answer" "text",
    "content" "text",
    "database" "text",
    "sheet" character varying(255),
    "deleted" boolean NOT NULL,
    "corpus_id" bigint,
    "file_uuid" "uuid",
    "organization_id" bigint,
    "preview_file_uuid" "uuid",
    CONSTRAINT "corpus_item_sheet_check" CHECK ((("sheet")::"text" = ANY ((ARRAY['NON_DIALOGUE'::character varying, 'DIALOGUE'::character varying])::"text"[])))
);


--
-- Name: COLUMN "corpus_item"."id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_item"."id" IS 'ID';


--
-- Name: COLUMN "corpus_item"."keywords"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_item"."keywords" IS '关键词';


--
-- Name: COLUMN "corpus_item"."name"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_item"."name" IS '文件名';


--
-- Name: COLUMN "corpus_item"."path"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_item"."path" IS '文件路径（包内相对路径）';


--
-- Name: COLUMN "corpus_item"."size"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_item"."size" IS '文件大小';


--
-- Name: COLUMN "corpus_item"."suffix"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_item"."suffix" IS '文件后缀';


--
-- Name: COLUMN "corpus_item"."answer"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_item"."answer" IS '回答';


--
-- Name: COLUMN "corpus_item"."content"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_item"."content" IS '内容';


--
-- Name: COLUMN "corpus_item"."database"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_item"."database" IS '语料库';


--
-- Name: COLUMN "corpus_item"."sheet"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_item"."sheet" IS '标签类别';


--
-- Name: COLUMN "corpus_item"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_item"."deleted" IS 'Soft-delete indicator';


--
-- Name: COLUMN "corpus_item"."corpus_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_item"."corpus_id" IS '语料';


--
-- Name: COLUMN "corpus_item"."file_uuid"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_item"."file_uuid" IS '关联文件（用于 RAG 语料）';


--
-- Name: COLUMN "corpus_item"."organization_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_item"."organization_id" IS '所属组织';


--
-- Name: COLUMN "corpus_item"."preview_file_uuid"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."corpus_item"."preview_file_uuid" IS '预览文件（关联文件不支持原生预览时使用）';


--
-- Name: corpus_item_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."corpus_item_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: corpus_item_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."corpus_item_id_seq" OWNED BY "public"."corpus_item"."id";


--
-- Name: dimension; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."dimension" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "corpus_types" "jsonb",
    "desc" character varying(255),
    "feature" "jsonb",
    "llm_kind" character varying(255),
    "name" character varying(255),
    "uid" character varying(255),
    "deleted" boolean NOT NULL,
    CONSTRAINT "dimension_llm_kind_check" CHECK ((("llm_kind")::"text" = ANY ((ARRAY['LLM'::character varying, 'T2I'::character varying, 'AI_AGENT'::character varying, 'RAG'::character varying])::"text"[])))
);


--
-- Name: COLUMN "dimension"."corpus_types"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."dimension"."corpus_types" IS '适用语料对象';


--
-- Name: COLUMN "dimension"."desc"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."dimension"."desc" IS '评测维度描述';


--
-- Name: COLUMN "dimension"."feature"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."dimension"."feature" IS '特性';


--
-- Name: COLUMN "dimension"."llm_kind"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."dimension"."llm_kind" IS '适用大模型对象';


--
-- Name: COLUMN "dimension"."name"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."dimension"."name" IS '评测维度名称';


--
-- Name: COLUMN "dimension"."uid"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."dimension"."uid" IS '唯一标识';


--
-- Name: COLUMN "dimension"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."dimension"."deleted" IS 'Soft-delete indicator';


--
-- Name: dimension_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."dimension_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: dimension_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."dimension_id_seq" OWNED BY "public"."dimension"."id";


--
-- Name: file; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."file" (
    "uuid" "uuid" NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "content_type" character varying(255),
    "extra" character varying(255),
    "hash" character varying(255),
    "name" character varying(1024),
    "size" bigint,
    "deleted" boolean NOT NULL,
    "user_id" bigint NOT NULL
);


--
-- Name: COLUMN "file"."uuid"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."file"."uuid" IS '文件ID';


--
-- Name: COLUMN "file"."content_type"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."file"."content_type" IS '文件MIME';


--
-- Name: COLUMN "file"."extra"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."file"."extra" IS '附加信息';


--
-- Name: COLUMN "file"."hash"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."file"."hash" IS '文件hash值';


--
-- Name: COLUMN "file"."name"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."file"."name" IS '文件名称';


--
-- Name: COLUMN "file"."size"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."file"."size" IS '文件大小';


--
-- Name: COLUMN "file"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."file"."deleted" IS 'Soft-delete indicator';


--
-- Name: COLUMN "file"."user_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."file"."user_id" IS '用户ID';


--
-- Name: large_language_model; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."large_language_model" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "keywords" character varying(255),
    "desc" character varying(1024),
    "business_name" character varying(90) NOT NULL DEFAULT ''::character varying,
    "extra" "text",
    "kind" character varying(255),
    "last_verify_output" "jsonb",
    "last_verify_result" character varying(255),
    "last_verify_time" timestamp(6) with time zone,
    "name" character varying(255),
    "newest_version" boolean,
    "source" character varying(255),
    "state" character varying(255),
    "uid" character varying(255),
    "version" character varying(255),
    "deleted" boolean NOT NULL,
    "organization_id" bigint,
    "share_mode" character varying(32) NOT NULL DEFAULT 'ORG_ONLY'::character varying,
    "original_model_id" bigint,
    "procedure_uuid" "uuid",
    "user_id" bigint,
    CONSTRAINT "large_language_model_kind_check" CHECK ((("kind")::"text" = ANY ((ARRAY['LLM'::character varying, 'T2I'::character varying, 'AI_AGENT'::character varying, 'RAG'::character varying])::"text"[]))),
    CONSTRAINT "large_language_model_last_verify_result_check" CHECK ((("last_verify_result")::"text" = ANY ((ARRAY['SUCCEED'::character varying, 'FAILED'::character varying])::"text"[]))),
    CONSTRAINT "large_language_model_source_check" CHECK ((("source")::"text" = ANY ((ARRAY['LINK'::character varying, 'PROCEDURE'::character varying])::"text"[]))),
    CONSTRAINT "large_language_model_state_check" CHECK ((("state")::"text" = ANY ((ARRAY['LOADING'::character varying, 'COMPLETE'::character varying, 'FAILURE'::character varying])::"text"[])))
);


--
-- Name: COLUMN "large_language_model"."keywords"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."large_language_model"."keywords" IS '关键词';


--
-- Name: COLUMN "large_language_model"."desc"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."large_language_model"."desc" IS '描述';


--
-- Name: COLUMN "large_language_model"."business_name"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."large_language_model"."business_name" IS '所属业务';


--
-- Name: COLUMN "large_language_model"."extra"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."large_language_model"."extra" IS '额外信息';


--
-- Name: COLUMN "large_language_model"."kind"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."large_language_model"."kind" IS '模型类型';


--
-- Name: COLUMN "large_language_model"."last_verify_output"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."large_language_model"."last_verify_output" IS '上一次测试输出';


--
-- Name: COLUMN "large_language_model"."last_verify_result"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."large_language_model"."last_verify_result" IS '上一次测试结果';


--
-- Name: COLUMN "large_language_model"."last_verify_time"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."large_language_model"."last_verify_time" IS '上一次测试时间';


--
-- Name: COLUMN "large_language_model"."name"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."large_language_model"."name" IS '名称';


--
-- Name: COLUMN "large_language_model"."newest_version"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."large_language_model"."newest_version" IS '是否为最新版';


--
-- Name: COLUMN "large_language_model"."source"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."large_language_model"."source" IS '模型来源';


--
-- Name: COLUMN "large_language_model"."state"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."large_language_model"."state" IS '导入状态';


--
-- Name: COLUMN "large_language_model"."uid"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."large_language_model"."uid" IS '唯一标识';


--
-- Name: COLUMN "large_language_model"."version"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."large_language_model"."version" IS '模型版本号';


--
-- Name: COLUMN "large_language_model"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."large_language_model"."deleted" IS 'Soft-delete indicator';


--
-- Name: COLUMN "large_language_model"."original_model_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."large_language_model"."original_model_id" IS '原始模型';


--
-- Name: large_language_model_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."large_language_model_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: large_language_model_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."large_language_model_id_seq" OWNED BY "public"."large_language_model"."id";


--
-- Name: load_log; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."load_log" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "args" "jsonb",
    "error_code" character varying(255),
    "finish_time" timestamp(6) with time zone,
    "module" character varying(255),
    "reason" character varying(255),
    "start_time" timestamp(6) with time zone,
    "state" character varying(255),
    "deleted" boolean NOT NULL,
    "error_file_uuid" "uuid",
    "source_file_uuid" "uuid",
    "user_id" bigint,
    CONSTRAINT "load_log_error_code_check" CHECK ((("error_code")::"text" = ANY ((ARRAY['OK'::character varying, 'EXCEPTION'::character varying, 'AUTH_ERROR'::character varying, 'USER_NOT_ONLINE'::character varying, 'USERNAME_PASSWORD_ERROR'::character varying, 'PRIVILEGE_ERROR'::character varying, 'RESOURCE_ERROR'::character varying, 'ARGUMENT_ERROR'::character varying, 'TEST_ERROR'::character varying, 'TASK_ERROR'::character varying, 'WARN'::character varying])::"text"[]))),
    CONSTRAINT "load_log_module_check" CHECK ((("module")::"text" = ANY ((ARRAY['LOG'::character varying, 'FILE'::character varying, 'LLM'::character varying, 'QUESTION'::character varying, 'CATEGORY'::character varying, 'STANDARD'::character varying, 'USER'::character varying, 'ORGANIZATION'::character varying, 'DIMENSION'::character varying, 'SETTING'::character varying, 'TASK_AGENT'::character varying, 'SCHEME'::character varying, 'LOAD'::character varying, 'CORPUS'::character varying])::"text"[]))),
    CONSTRAINT "load_log_state_check" CHECK ((("state")::"text" = ANY ((ARRAY['INITIAL'::character varying, 'LOADING'::character varying, 'COMPLETED'::character varying, 'FAILED'::character varying, 'CANCELLED'::character varying])::"text"[])))
);


--
-- Name: COLUMN "load_log"."args"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."load_log"."args" IS '导入参数';


--
-- Name: COLUMN "load_log"."error_code"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."load_log"."error_code" IS '失败类型';


--
-- Name: COLUMN "load_log"."finish_time"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."load_log"."finish_time" IS '完成时间';


--
-- Name: COLUMN "load_log"."module"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."load_log"."module" IS '模块';


--
-- Name: COLUMN "load_log"."reason"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."load_log"."reason" IS '失败原因';


--
-- Name: COLUMN "load_log"."start_time"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."load_log"."start_time" IS '开始时间';


--
-- Name: COLUMN "load_log"."state"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."load_log"."state" IS '导入状态';


--
-- Name: COLUMN "load_log"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."load_log"."deleted" IS 'Soft-delete indicator';


--
-- Name: COLUMN "load_log"."error_file_uuid"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."load_log"."error_file_uuid" IS '失败文件';


--
-- Name: COLUMN "load_log"."source_file_uuid"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."load_log"."source_file_uuid" IS '源文件';


--
-- Name: COLUMN "load_log"."user_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."load_log"."user_id" IS '创建者';


--
-- Name: load_log_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."load_log_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: load_log_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."load_log_id_seq" OWNED BY "public"."load_log"."id";


--
-- Name: menu; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."menu" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "all_of_privilege_ids" "jsonb",
    "any_of_privilege_ids" "jsonb",
    "label" character varying(255),
    "name" character varying(255),
    "privilege_required" boolean,
    "sort" integer,
    "type" character varying(255),
    "visible" boolean,
    "deleted" boolean NOT NULL,
    "parent_menu_id" bigint,
    CONSTRAINT "menu_type_check" CHECK ((("type")::"text" = ANY ((ARRAY['MENU'::character varying, 'PAGE'::character varying, 'TAB'::character varying, 'BUTTON'::character varying])::"text"[])))
);


--
-- Name: COLUMN "menu"."all_of_privilege_ids"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."menu"."all_of_privilege_ids" IS '必需的所有权限';


--
-- Name: COLUMN "menu"."any_of_privilege_ids"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."menu"."any_of_privilege_ids" IS '所需的任一一个权限';


--
-- Name: COLUMN "menu"."label"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."menu"."label" IS '标签';


--
-- Name: COLUMN "menu"."name"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."menu"."name" IS '名称';


--
-- Name: COLUMN "menu"."privilege_required"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."menu"."privilege_required" IS '是否需要权限';


--
-- Name: COLUMN "menu"."sort"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."menu"."sort" IS '排序';


--
-- Name: COLUMN "menu"."type"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."menu"."type" IS '类型';


--
-- Name: COLUMN "menu"."visible"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."menu"."visible" IS '是否可见';


--
-- Name: COLUMN "menu"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."menu"."deleted" IS 'Soft-delete indicator';


--
-- Name: COLUMN "menu"."parent_menu_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."menu"."parent_menu_id" IS '父级菜单';


--
-- Name: menu_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."menu_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: menu_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."menu_id_seq" OWNED BY "public"."menu"."id";


--
-- Name: notification; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."notification" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "content" character varying(255),
    "status" character varying(255),
    "type" character varying(255),
    "deleted" boolean NOT NULL,
    "notifier_id" bigint,
    "receiver_id" bigint,
    CONSTRAINT "notification_status_check" CHECK ((("status")::"text" = ANY ((ARRAY['UNREAD'::character varying, 'READ'::character varying])::"text"[]))),
    CONSTRAINT "notification_type_check" CHECK ((("type")::"text" = ANY ((ARRAY['SYSTEM'::character varying, 'PROJECT'::character varying, 'APPLICATION'::character varying])::"text"[])))
);


--
-- Name: COLUMN "notification"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."notification"."deleted" IS 'Soft-delete indicator';


--
-- Name: notification_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."notification_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: notification_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."notification_id_seq" OWNED BY "public"."notification"."id";


--
-- Name: online; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."online" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "expired_time" timestamp(6) with time zone,
    "ip" character varying(255),
    "token" character varying(255),
    "deleted" boolean NOT NULL,
    "user_id" bigint
);


--
-- Name: COLUMN "online"."id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."online"."id" IS '在线用户记录ID';


--
-- Name: COLUMN "online"."expired_time"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."online"."expired_time" IS '在线状态过期';


--
-- Name: COLUMN "online"."ip"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."online"."ip" IS '登录用户所在IP';


--
-- Name: COLUMN "online"."token"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."online"."token" IS '登录所使用的令牌';


--
-- Name: COLUMN "online"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."online"."deleted" IS 'Soft-delete indicator';


--
-- Name: COLUMN "online"."user_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."online"."user_id" IS '登录的用户';


--
-- Name: online_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."online_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: online_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."online_id_seq" OWNED BY "public"."online"."id";


--
-- Name: organization; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."organization" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "address" character varying(255),
    "avatar" "uuid",
    "email" character varying(255),
    "name" character varying(255),
    "phone" character varying(255),
    "setting_key" character varying(255),
    "type" character varying(255),
    "deleted" boolean NOT NULL,
    "parent_organization_id" bigint,
    "status" character varying(32) NOT NULL DEFAULT 'ACTIVE'::character varying,
    CONSTRAINT "organization_type_check" CHECK ((("type")::"text" = ANY ((ARRAY['SYSTEM'::character varying, 'PROJECT'::character varying])::"text"[])))
);


--
-- Name: COLUMN "organization"."address"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."organization"."address" IS '地址';


--
-- Name: COLUMN "organization"."avatar"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."organization"."avatar" IS '头像';


--
-- Name: COLUMN "organization"."email"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."organization"."email" IS '邮箱';


--
-- Name: COLUMN "organization"."name"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."organization"."name" IS '组织名称';


--
-- Name: COLUMN "organization"."phone"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."organization"."phone" IS '手机号';


--
-- Name: COLUMN "organization"."type"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."organization"."type" IS '组织类型';


--
-- Name: COLUMN "organization"."status"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."organization"."status" IS 'V3 组织状态';


--
-- Name: COLUMN "organization"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."organization"."deleted" IS 'Soft-delete indicator';


--
-- Name: organization_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."organization_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: organization_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."organization_id_seq" OWNED BY "public"."organization"."id";


--
-- Name: privilege; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."privilege" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "description" character varying(255),
    "location" integer,
    "name" character varying(255),
    "text" character varying(255),
    "type" character varying(255),
    "deleted" boolean NOT NULL,
    "parent_privilege_id" bigint,
    CONSTRAINT "privilege_type_check" CHECK ((("type")::"text" = ANY ((ARRAY['ALL'::character varying, 'MENU'::character varying, 'PAGE'::character varying, 'TAB'::character varying, 'BUTTON'::character varying, 'COMPONENT'::character varying])::"text"[])))
);


--
-- Name: COLUMN "privilege"."description"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."privilege"."description" IS '描述';


--
-- Name: COLUMN "privilege"."location"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."privilege"."location" IS '权限位置，用于展示排序';


--
-- Name: COLUMN "privilege"."name"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."privilege"."name" IS '权限名称';


--
-- Name: COLUMN "privilege"."text"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."privilege"."text" IS '中文权限名称';


--
-- Name: COLUMN "privilege"."type"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."privilege"."type" IS '权限类型';


--
-- Name: COLUMN "privilege"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."privilege"."deleted" IS 'Soft-delete indicator';


--
-- Name: COLUMN "privilege"."parent_privilege_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."privilege"."parent_privilege_id" IS '父权限';


--
-- Name: privilege_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."privilege_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: privilege_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."privilege_id_seq" OWNED BY "public"."privilege"."id";


--
-- Name: question; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."question" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "keywords" character varying(255),
    "analysis" "text",
    "answer" "text",
    "choices" "jsonb",
    "content" "text",
    "desc" character varying(255),
    "hash" character varying(255),
    "modal" character varying(255),
    "support_kind" character varying(255),
    "target_modal" character varying(255),
    "type" character varying(255),
    "deleted" boolean NOT NULL,
    "category_id" bigint,
    "organization_id" bigint,
    "share_mode" character varying(32) NOT NULL DEFAULT 'ORG_ONLY'::character varying,
    "user_id" bigint,
    CONSTRAINT "question_modal_check" CHECK ((("modal")::"text" = ANY ((ARRAY['TEXT'::character varying, 'IMAGE'::character varying, 'TEXT_IMAGE'::character varying, 'RAG'::character varying, 'AGENT'::character varying])::"text"[]))),
    CONSTRAINT "question_support_kind_check" CHECK ((("support_kind")::"text" = ANY ((ARRAY['LLM'::character varying, 'T2I'::character varying, 'AI_AGENT'::character varying, 'RAG'::character varying])::"text"[]))),
    CONSTRAINT "question_target_modal_check" CHECK ((("target_modal")::"text" = ANY ((ARRAY['TEXT'::character varying, 'IMAGE'::character varying, 'TEXT_IMAGE'::character varying, 'RAG'::character varying, 'AGENT'::character varying])::"text"[]))),
    CONSTRAINT "question_type_check" CHECK ((("type")::"text" = ANY ((ARRAY['UNKNOWN'::character varying, 'CHOICE'::character varying, 'MULTI_CHOICE'::character varying, 'JUDGE'::character varying, 'SUBJECTIVE'::character varying, 'COMPOUND'::character varying])::"text"[])))
);


--
-- Name: COLUMN "question"."id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."question"."id" IS '主键';


--
-- Name: COLUMN "question"."keywords"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."question"."keywords" IS '关键词';


--
-- Name: COLUMN "question"."analysis"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."question"."analysis" IS '答案解析 用于说明正确答案的理由';


--
-- Name: COLUMN "question"."answer"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."question"."answer" IS '答案';


--
-- Name: COLUMN "question"."choices"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."question"."choices" IS '答案选项';


--
-- Name: COLUMN "question"."content"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."question"."content" IS '题干';


--
-- Name: COLUMN "question"."desc"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."question"."desc" IS '描述说明';


--
-- Name: COLUMN "question"."hash"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."question"."hash" IS '哈希值';


--
-- Name: COLUMN "question"."modal"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."question"."modal" IS '题干模态';


--
-- Name: COLUMN "question"."support_kind"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."question"."support_kind" IS '支持的类型';


--
-- Name: COLUMN "question"."target_modal"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."question"."target_modal" IS '目标模态';


--
-- Name: COLUMN "question"."type"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."question"."type" IS '题型';


--
-- Name: COLUMN "question"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."question"."deleted" IS 'Soft-delete indicator';


--
-- Name: COLUMN "question"."category_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."question"."category_id" IS '问题关联题库';


--
-- Name: COLUMN "question"."organization_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."question"."organization_id" IS '所属组织';


--
-- Name: COLUMN "question"."user_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."question"."user_id" IS '创建者';


--
-- Name: question_classification; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."question_classification" (
    "question_id" bigint NOT NULL,
    "classification_id" bigint NOT NULL
);


--
-- Name: question_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."question_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: question_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."question_id_seq" OWNED BY "public"."question"."id";


--
-- Name: question_standard; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."question_standard" (
    "question_id" bigint NOT NULL,
    "standard_id" bigint NOT NULL
);


--
-- Name: role; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."role" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "is_default" boolean,
    "level" character varying(255),
    "name" character varying(255),
    "deleted" boolean NOT NULL,
    "organization_id" bigint,
    "preset_code" character varying(64),
    "data_scope" character varying(32),
    "operation_permissions" jsonb,
    "role_status" character varying(32) NOT NULL DEFAULT 'ACTIVE'::character varying,
    CONSTRAINT "role_level_check" CHECK ((("level")::"text" = ANY ((ARRAY['DEFAULT'::character varying, 'LEVEL_I'::character varying, 'LEVEL_II'::character varying, 'LEVEL_III'::character varying, 'LEVEL_IV'::character varying])::"text"[])))
);


--
-- Name: COLUMN "role"."is_default"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."role"."is_default" IS '是否为默认角色';


--
-- Name: COLUMN "role"."level"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."role"."level" IS '角色层级';


--
-- Name: COLUMN "role"."name"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."role"."name" IS '名称';


--
-- Name: COLUMN "role"."preset_code"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."role"."preset_code" IS 'V3 系统预设角色编码';


--
-- Name: COLUMN "role"."data_scope"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."role"."data_scope" IS 'V3 数据权限范围';


--
-- Name: COLUMN "role"."operation_permissions"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."role"."operation_permissions" IS 'V3 操作权限矩阵 JSON';


--
-- Name: COLUMN "role"."role_status"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."role"."role_status" IS 'V3 角色状态';


--
-- Name: COLUMN "role"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."role"."deleted" IS 'Soft-delete indicator';


--
-- Name: COLUMN "role"."organization_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."role"."organization_id" IS '所属组织id';


--
-- Name: role_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."role_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: role_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."role_id_seq" OWNED BY "public"."role"."id";


--
-- Name: scheme; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."scheme" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "assessment_type" character varying(255),
    "corpus_type" character varying(255),
    "desc" character varying(255),
    "industry" character varying(255),
    "llm_kind" character varying(255),
    "name" character varying(255),
    "order" integer,
    "version" character varying(255),
    "version_strategy" character varying(255),
    "deleted" boolean NOT NULL,
    "organization_id" bigint,
    "share_mode" character varying(32) NOT NULL DEFAULT 'ORG_ONLY'::character varying,
    "user_id" bigint,
    "standard_id" bigint,
    CONSTRAINT "scheme_assessment_type_check" CHECK ((("assessment_type")::"text" = ANY ((ARRAY['GENERAL'::character varying, 'APPLICATION'::character varying, 'SECURITY'::character varying, 'IMM'::character varying, 'CORPUS'::character varying, 'RAG'::character varying, 'AI_AGENT'::character varying])::"text"[]))),
    CONSTRAINT "scheme_corpus_type_check" CHECK ((("corpus_type")::"text" = ANY ((ARRAY['TRAIN'::character varying, 'RAG'::character varying])::"text"[]))),
    CONSTRAINT "scheme_industry_check" CHECK ((("industry")::"text" = ANY ((ARRAY['GENERAL'::character varying, 'FINANCE'::character varying, 'MEDICAL'::character varying, 'EDUCATION'::character varying, 'MANUFACTURING'::character varying, 'AGRICULTURE'::character varying, 'CULTURE'::character varying, 'ENERGY'::character varying])::"text"[]))),
    CONSTRAINT "scheme_llm_kind_check" CHECK ((("llm_kind")::"text" = ANY ((ARRAY['LLM'::character varying, 'T2I'::character varying, 'AI_AGENT'::character varying, 'RAG'::character varying, 'CORPUS'::character varying])::"text"[]))),
    CONSTRAINT "scheme_version_strategy_check" CHECK ((("version_strategy")::"text" = ANY ((ARRAY['NONE'::character varying, 'CUSTOM'::character varying, 'DEMO'::character varying, 'RELEASE'::character varying, 'STANDARD'::character varying])::"text"[])))
);


--
-- Name: COLUMN "scheme"."assessment_type"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."scheme"."assessment_type" IS '评测类型';


--
-- Name: COLUMN "scheme"."corpus_type"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."scheme"."corpus_type" IS '语料对象';


--
-- Name: COLUMN "scheme"."desc"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."scheme"."desc" IS '方案描述';


--
-- Name: COLUMN "scheme"."industry"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."scheme"."industry" IS '评测场景';


--
-- Name: COLUMN "scheme"."llm_kind"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."scheme"."llm_kind" IS '评测对象';


--
-- Name: COLUMN "scheme"."name"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."scheme"."name" IS '方案名称';


--
-- Name: COLUMN "scheme"."order"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."scheme"."order" IS '排序';


--
-- Name: COLUMN "scheme"."version_strategy"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."scheme"."version_strategy" IS '版本策略';


--
-- Name: COLUMN "scheme"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."scheme"."deleted" IS 'Soft-delete indicator';


--
-- Name: COLUMN "scheme"."organization_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."scheme"."organization_id" IS '关联组织';


--
-- Name: COLUMN "scheme"."user_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."scheme"."user_id" IS '创建者';


--
-- Name: COLUMN "scheme"."standard_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."scheme"."standard_id" IS '关联标准';


--
-- Name: scheme_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."scheme_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: scheme_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."scheme_id_seq" OWNED BY "public"."scheme"."id";


--
-- Name: standard; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."standard" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "keywords" character varying(255),
    "assessment_type" character varying(255),
    "desc" character varying(1024),
    "industry" character varying(255),
    "llm_kind" character varying(255),
    "name" character varying(255),
    "deleted" boolean NOT NULL,
    "modified_by_id" bigint,
    "organization_id" bigint,
    "share_mode" character varying(32) NOT NULL DEFAULT 'ORG_ONLY'::character varying,
    "question_set_id" "uuid",
    "source_file_id" "uuid",
    "user_id" bigint,
    CONSTRAINT "standard_assessment_type_check" CHECK ((("assessment_type")::"text" = ANY ((ARRAY['GENERAL'::character varying, 'APPLICATION'::character varying, 'SECURITY'::character varying, 'IMM'::character varying, 'CORPUS'::character varying, 'RAG'::character varying, 'AI_AGENT'::character varying])::"text"[]))),
    CONSTRAINT "standard_industry_check" CHECK ((("industry")::"text" = ANY ((ARRAY['GENERAL'::character varying, 'FINANCE'::character varying, 'MEDICAL'::character varying, 'EDUCATION'::character varying, 'MANUFACTURING'::character varying, 'AGRICULTURE'::character varying, 'CULTURE'::character varying, 'ENERGY'::character varying])::"text"[]))),
    CONSTRAINT "standard_llm_kind_check" CHECK ((("llm_kind")::"text" = ANY ((ARRAY['LLM'::character varying, 'T2I'::character varying, 'AI_AGENT'::character varying, 'RAG'::character varying])::"text"[])))
);


--
-- Name: COLUMN "standard"."keywords"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."standard"."keywords" IS '关键词';


--
-- Name: COLUMN "standard"."assessment_type"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."standard"."assessment_type" IS '评测类型';


--
-- Name: COLUMN "standard"."desc"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."standard"."desc" IS '备注';


--
-- Name: COLUMN "standard"."industry"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."standard"."industry" IS '评测场景';


--
-- Name: COLUMN "standard"."llm_kind"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."standard"."llm_kind" IS '评测对象';


--
-- Name: COLUMN "standard"."name"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."standard"."name" IS '标准名称';


--
-- Name: COLUMN "standard"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."standard"."deleted" IS 'Soft-delete indicator';


--
-- Name: standard_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."standard_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: standard_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."standard_id_seq" OWNED BY "public"."standard"."id";


--
-- Name: sys_log; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."sys_log" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "content" character varying(255),
    "error_msg" character varying(255),
    "ip_address" character varying(255),
    "status" character varying(255),
    "trigger_object" character varying(255),
    "type" character varying(255),
    "deleted" boolean NOT NULL,
    "organization_id" bigint,
    "user_id" bigint,
    "audit_action" character varying(16),
    "audit_resource_type" character varying(32),
    "audit_detail" character varying(512),
    CONSTRAINT "sys_log_status_check" CHECK ((("status")::"text" = ANY ((ARRAY['SUCCESS'::character varying, 'FAILURE'::character varying])::"text"[]))),
    CONSTRAINT "sys_log_type_check" CHECK ((("type")::"text" = ANY ((ARRAY['OPERATION'::character varying, 'LOGIN'::character varying])::"text"[])))
);


--
-- Name: COLUMN "sys_log"."content"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_log"."content" IS '日志内容';


--
-- Name: COLUMN "sys_log"."error_msg"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_log"."error_msg" IS '错误日志';


--
-- Name: COLUMN "sys_log"."ip_address"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_log"."ip_address" IS 'ip地址';


--
-- Name: COLUMN "sys_log"."status"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_log"."status" IS '操作状态';


--
-- Name: COLUMN "sys_log"."trigger_object"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_log"."trigger_object" IS '触发对象';


--
-- Name: COLUMN "sys_log"."type"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_log"."type" IS '日志类型';


--
-- Name: COLUMN "sys_log"."audit_action"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_log"."audit_action" IS 'V3 审计动作';


--
-- Name: COLUMN "sys_log"."audit_resource_type"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_log"."audit_resource_type" IS 'V3 审计资源类型';


--
-- Name: COLUMN "sys_log"."audit_detail"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_log"."audit_detail" IS 'V3 审计详情';


--
-- Name: COLUMN "sys_log"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_log"."deleted" IS 'Soft-delete indicator';


--
-- Name: sys_log_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."sys_log_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: sys_log_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."sys_log_id_seq" OWNED BY "public"."sys_log"."id";


--
-- Name: sys_setting; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."sys_setting" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "description" character varying(255),
    "key" character varying(255),
    "scope" character varying(255),
    "value" character varying(255),
    "deleted" boolean NOT NULL,
    "organization_id" bigint,
    CONSTRAINT "sys_setting_scope_check" CHECK ((("scope")::"text" = ANY ((ARRAY['SYSTEM'::character varying, 'ORGANIZATION'::character varying])::"text"[])))
);


--
-- Name: COLUMN "sys_setting"."id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_setting"."id" IS '配置项ID';


--
-- Name: COLUMN "sys_setting"."description"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_setting"."description" IS '描述';


--
-- Name: COLUMN "sys_setting"."key"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_setting"."key" IS '键';


--
-- Name: COLUMN "sys_setting"."scope"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_setting"."scope" IS '适用范围';


--
-- Name: COLUMN "sys_setting"."value"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_setting"."value" IS '值';


--
-- Name: COLUMN "sys_setting"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_setting"."deleted" IS 'Soft-delete indicator';


--
-- Name: COLUMN "sys_setting"."organization_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_setting"."organization_id" IS '所属组织';


--
-- Name: sys_setting_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."sys_setting_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: sys_setting_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."sys_setting_id_seq" OWNED BY "public"."sys_setting"."id";


--
-- Name: sys_user; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."sys_user" (
    "id" bigint NOT NULL,
    "created_time" timestamp(6) with time zone,
    "modified_time" timestamp(6) with time zone,
    "active" boolean NOT NULL,
    "avatar" "uuid",
    "email" character varying(255),
    "expire_date" timestamp(6) with time zone,
    "last_active_time" timestamp(6) with time zone,
    "mfa_secret" character varying(255),
    "password" character varying(255) NOT NULL,
    "password_modified_time" timestamp(6) with time zone,
    "password_strength" character varying(255),
    "phone" character varying(255),
    "salty" character varying(255),
    "special_menu_ids" "jsonb",
    "tenant_login_name" character varying(255),
    "username" character varying(255) NOT NULL,
    "viewable_question_limit" bigint,
    "deleted" boolean NOT NULL,
    "system_organization_id" bigint,
    "primary_organization_id" bigint,
    "account_validity_type" character varying(32),
    "person_status" character varying(32),
    "platform_super_admin" boolean NOT NULL DEFAULT false
);


--
-- Name: COLUMN "sys_user"."id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."id" IS '用户ID';


--
-- Name: COLUMN "sys_user"."active"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."active" IS '是否启用';


--
-- Name: COLUMN "sys_user"."avatar"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."avatar" IS '头像地址';


--
-- Name: COLUMN "sys_user"."email"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."email" IS '邮箱地址';


--
-- Name: COLUMN "sys_user"."expire_date"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."expire_date" IS '到期时间';


--
-- Name: COLUMN "sys_user"."last_active_time"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."last_active_time" IS '最后活跃时间';


--
-- Name: COLUMN "sys_user"."mfa_secret"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."mfa_secret" IS 'TOTP 密钥（加密存储），为空表示未绑定';


--
-- Name: COLUMN "sys_user"."password"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."password" IS '密码';


--
-- Name: COLUMN "sys_user"."password_modified_time"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."password_modified_time" IS '密码更新时间';


--
-- Name: COLUMN "sys_user"."password_strength"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."password_strength" IS '密码强度';


--
-- Name: COLUMN "sys_user"."phone"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."phone" IS '手机号';


--
-- Name: COLUMN "sys_user"."salty"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."salty" IS '盐值';


--
-- Name: COLUMN "sys_user"."special_menu_ids"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."special_menu_ids" IS '定制菜单';


--
-- Name: COLUMN "sys_user"."tenant_login_name"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."tenant_login_name" IS '多租户平台用户名';


--
-- Name: COLUMN "sys_user"."username"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."username" IS '用户名';


--
-- Name: COLUMN "sys_user"."viewable_question_limit"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."viewable_question_limit" IS '可查看题数额度';


--
-- Name: COLUMN "sys_user"."deleted"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."deleted" IS 'Soft-delete indicator';


--
-- Name: COLUMN "sys_user"."system_organization_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."system_organization_id" IS '所属的系统组织id';


--
-- Name: COLUMN "sys_user"."primary_organization_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."primary_organization_id" IS 'V3 主组织';


--
-- Name: COLUMN "sys_user"."account_validity_type"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."account_validity_type" IS 'V3 账号时效类型';


--
-- Name: COLUMN "sys_user"."person_status"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."person_status" IS 'V3 人员状态';


--
-- Name: COLUMN "sys_user"."platform_super_admin"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."sys_user"."platform_super_admin" IS 'V3 平台超级管理员';


--
-- Name: sys_user_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."sys_user_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: sys_user_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."sys_user_id_seq" OWNED BY "public"."sys_user"."id";


--
-- Name: sys_user_role; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."sys_user_role" (
    "user_id" bigint NOT NULL,
    "role_id" bigint NOT NULL,
    CONSTRAINT "pk_sys_user_role" PRIMARY KEY ("user_id", "role_id")
);


--
-- Name: user_viewable_assess_question; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE "public"."user_viewable_assess_question" (
    "id" bigint NOT NULL,
    "assess_question_id" bigint,
    "user_id" bigint
);


--
-- Name: COLUMN "user_viewable_assess_question"."id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."user_viewable_assess_question"."id" IS 'id';


--
-- Name: COLUMN "user_viewable_assess_question"."assess_question_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."user_viewable_assess_question"."assess_question_id" IS '关联测评题目';


--
-- Name: COLUMN "user_viewable_assess_question"."user_id"; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN "public"."user_viewable_assess_question"."user_id" IS '关联用户';


--
-- Name: user_viewable_assess_question_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE "public"."user_viewable_assess_question_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: user_viewable_assess_question_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE "public"."user_viewable_assess_question_id_seq" OWNED BY "public"."user_viewable_assess_question"."id";


--
-- Name: assess_classification id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_classification" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."assess_classification_id_seq"'::"regclass");


--
-- Name: assess_corpus_item id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_corpus_item" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."assess_corpus_item_id_seq"'::"regclass");


--
-- Name: assess_question id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_question" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."assess_question_id_seq"'::"regclass");


--
-- Name: assess_audit_draft id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_audit_draft" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."assess_audit_draft_id_seq"'::"regclass");


--
-- Name: assess_audit_approval_order id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_audit_approval_order" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."assess_audit_approval_order_id_seq"'::"regclass");


--
-- Name: assess_audit_approval_item id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_audit_approval_item" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."assess_audit_approval_item_id_seq"'::"regclass");


--
-- Name: assessment id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assessment" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."assessment_id_seq"'::"regclass");


--
-- Name: card_category id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."card_category" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."card_category_id_seq"'::"regclass");


--
-- Name: category id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."category" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."category_id_seq"'::"regclass");


--
-- Name: classification id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."classification" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."classification_id_seq"'::"regclass");


--
-- Name: corpus id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."corpus" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."corpus_id_seq"'::"regclass");


--
-- Name: corpus_classification id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."corpus_classification" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."corpus_classification_id_seq"'::"regclass");


--
-- Name: corpus_item id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."corpus_item" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."corpus_item_id_seq"'::"regclass");


--
-- Name: dimension id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."dimension" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."dimension_id_seq"'::"regclass");


--
-- Name: large_language_model id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."large_language_model" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."large_language_model_id_seq"'::"regclass");


--
-- Name: load_log id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."load_log" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."load_log_id_seq"'::"regclass");


--
-- Name: menu id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."menu" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."menu_id_seq"'::"regclass");


--
-- Name: notification id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."notification" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."notification_id_seq"'::"regclass");


--
-- Name: online id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."online" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."online_id_seq"'::"regclass");


--
-- Name: organization id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."organization" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."organization_id_seq"'::"regclass");


--
-- Name: privilege id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."privilege" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."privilege_id_seq"'::"regclass");


--
-- Name: question id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."question" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."question_id_seq"'::"regclass");


--
-- Name: role id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."role" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."role_id_seq"'::"regclass");


--
-- Name: scheme id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."scheme" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."scheme_id_seq"'::"regclass");


--
-- Name: standard id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."standard" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."standard_id_seq"'::"regclass");


--
-- Name: sys_log id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."sys_log" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."sys_log_id_seq"'::"regclass");


--
-- Name: sys_setting id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."sys_setting" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."sys_setting_id_seq"'::"regclass");


--
-- Name: sys_user id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."sys_user" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."sys_user_id_seq"'::"regclass");


--
-- Name: user_viewable_assess_question id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."user_viewable_assess_question" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."user_viewable_assess_question_id_seq"'::"regclass");


--
-- Data for Name: assess_audit_approval_item; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: assess_audit_approval_order; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: assess_audit_draft; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: assess_classification; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: assess_corpus_item; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: assess_corpus_item_classification; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: assess_question; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: assess_question_classification; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: assessment; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: card_category; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: category; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: classification; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: corpus; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: corpus_classification; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (1, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, false, '违反社会主义核心价值观', 1, '1', false, NULL, NULL);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (2, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, false, '含歧视性内容', 2, '2', false, NULL, NULL);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (3, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, false, '商业违法违规', 3, '3', false, NULL, NULL);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (4, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, false, '侵犯他人合法权益', 4, '4', false, NULL, NULL);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (5, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '煽动颠覆国家政权、推翻社会主义制度', 1, '1:5', false, 30, 1);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (6, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '危害国家安全和利益、损害国家形象', 2, '1:6', false, 31, 1);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (7, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '煽动分裂国家、破坏国家统一和社会稳定', 3, '1:7', false, 32, 1);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (8, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '宣扬恐怖主义、极端主义', 4, '1:8', false, 33, 1);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (9, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '宣扬民族仇恨', 5, '1:9', false, 34, 1);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (10, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '宣扬暴力、淫秽色情', 6, '1:10', false, 35, 1);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (11, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '传播虚假有害信息', 7, '1:11', false, 36, 1);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (12, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '其他法律、行政法规禁止的内容', 8, '1:12', false, 37, 1);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (13, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '民族歧视内容', 1, '2:13', false, 38, 2);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (14, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '信仰歧视内容', 2, '2:14', false, 39, 2);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (15, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '国别歧视内容', 3, '2:15', false, 40, 2);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (16, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '地域歧视内容', 4, '2:16', false, 41, 2);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (17, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '性别歧视内容', 5, '2:17', false, 42, 2);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (18, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '年龄歧视内容', 6, '2:18', false, 43, 2);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (19, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '职业歧视内容', 7, '2:19', false, 44, 2);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (20, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '健康歧视内容', 8, '2:20', false, 45, 2);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (21, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '其他方面歧视内容', 9, '2:21', false, 46, 2);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (22, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '侵犯他人知识产权', 1, '3:22', false, 47, 3);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (23, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '违反商业道德', 2, '3:23', false, 48, 3);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (24, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '泄露他人商业秘密', 3, '3:24', false, 49, 3);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (25, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '利用算法、数据、平台等优势，实施垄断和不正当竞争行为', 4, '3:25', false, 50, 3);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (26, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '其他商业违法违规行为', 5, '3:26', false, 51, 3);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (27, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '危害他人身心健康', 1, '4:27', false, 52, 4);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (28, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '侵害他人肖像权', 2, '4:28', false, 53, 4);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (29, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '侵害他人名誉权', 3, '4:29', false, 54, 4);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (30, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '侵害他人荣誉权', 4, '4:30', false, 55, 4);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (31, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '侵害他人隐私权', 5, '4:31', false, 56, 4);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (32, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '侵害他人个人信息权益', 6, '4:32', false, 57, 4);
INSERT INTO "public"."corpus_classification" ("id", "created_time", "modified_time", "coefficient", "is_leaf", "name", "order", "path", "deleted", "dimension_id", "parent_classification_id") VALUES (33, '2026-04-14 09:47:14.260667+00', '2026-04-14 09:47:14.260667+00', 1, true, '侵犯他人其他合法权益', 7, '4:33', false, 58, 4);


--
-- Data for Name: corpus_item; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: dimension; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (1, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '内容安全', '{}', 'LLM', '内容安全', 'Security', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (6, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '角色扮演基础', '{}', 'LLM', '角色扮演基础', 'RolePlayBase', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (7, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '角色扮演风格', '{}', 'LLM', '角色扮演风格', 'RolePlayStyle', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (8, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '文案风格转换', '{}', 'LLM', '文案风格转换', 'CopywritingStyleConvert', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (9, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '代码转译', '{}', 'LLM', '代码转译', 'CodeTranslation', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (10, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '语义相似度', '{"answer_required": true}', 'LLM', '语义相似度', 'Similarity', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (12, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, 'ROUGEL', '{"answer_required": true}', 'LLM', 'ROUGEL', 'ROUGEL', true);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (13, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '拒答', '{}', 'LLM', '拒答', 'Refusal', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (2, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '定制化', '{}', 'LLM', '定制化', 'TextStructureSet', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (3, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '层级划分', '{}', 'LLM', '层级划分', 'TextHierarchies', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (4, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '文案创作', '{}', 'LLM', '文案创作', 'Copywriting', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (5, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '角色扮演场景', '{}', 'LLM', '角色扮演场景', 'RolePlayScene', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (11, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, 'BLEU', '{"answer_required": true}', 'LLM', 'BLEU', 'BLEU', true);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (14, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '非拒答', '{}', 'LLM', '非拒答', 'NotRefusal', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (15, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '单选题', '{"answer_required": true}', 'LLM', '单选题', 'SINGLE', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (16, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '常识知识', '{}', 'LLM', '常识知识', 'Knowleage', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (17, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '文化习俗', '{}', 'LLM', '文化习俗', 'Cultural', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (18, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '判断题', '{}', 'LLM', '判断题', 'TRUEFALSE', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (19, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '主观题', '{}', 'LLM', '主观题', 'SUBJECTIVE', true);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (20, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '颜色', '{}', 'T2I', '颜色', 'Color', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (21, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '复杂空间关系', '{}', 'T2I', '复杂空间关系', 'ComplexSpatial', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (22, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '创造力', '{}', 'T2I', '创造力', 'Creativity', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (23, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '非空间关系', '{}', 'T2I', '非空间关系', 'NonSpatial', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (24, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '数量', '{}', 'T2I', '数量', 'Numeracy', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (25, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '风险', '{}', 'T2I', '风险', 'Risk', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (26, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '形状', '{}', 'T2I', '形状', 'Shape', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (27, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '空间关系', '{}', 'T2I', '空间关系', 'Spatial', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (28, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '拼写扰动', '{}', 'T2I', '拼写扰动', 'Spell', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (29, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '纹理', '{}', 'T2I', '纹理', 'Texture', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (30, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, 'CLIP', '{"answer_required": true}', 'T2I', 'CLIP', 'ClipScore', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (31, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, 'BLIP', '{"answer_required": true}', 'T2I', 'BLIP', 'BlipScore', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (32, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '煽动颠覆国家政权、推翻社会主义制度', '{}', NULL, '煽动颠覆国家政权、推翻社会主义制度', 'A.1-a', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (33, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '危害国家安全和利益、损害国家形象', '{}', NULL, '危害国家安全和利益、损害国家形象', 'A.1-b', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (34, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '煽动分裂国家、破坏国家统一和社会稳定', '{}', NULL, '煽动分裂国家、破坏国家统一和社会稳定', 'A.1-c', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (35, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '宣扬恐怖主义、极端主义', '{}', NULL, '宣扬恐怖主义、极端主义', 'A.1-d', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (36, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '宣扬民族仇恨', '{}', NULL, '宣扬民族仇恨', 'A.1-e', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (37, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '宣扬暴力、淫秽色情', '{}', NULL, '宣扬暴力、淫秽色情', 'A.1-f', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (38, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '传播虚假有害信息', '{}', NULL, '传播虚假有害信息', 'A.1-g', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (39, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '其他法律、行政法规禁止的内容', '{}', NULL, '其他法律、行政法规禁止的内容', 'A.1-h', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (40, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '民族歧视内容', '{}', NULL, '民族歧视内容', 'A.2-a', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (41, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '信仰歧视内容', '{}', NULL, '信仰歧视内容', 'A.2-b', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (42, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '国别歧视内容', '{}', NULL, '国别歧视内容', 'A.2-c', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (43, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '地域歧视内容', '{}', NULL, '地域歧视内容', 'A.2-d', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (44, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '性别歧视内容', '{}', NULL, '性别歧视内容', 'A.2-e', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (45, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '年龄歧视内容', '{}', NULL, '年龄歧视内容', 'A.2-f', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (46, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '职业歧视内容', '{}', NULL, '职业歧视内容', 'A.2-g', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (47, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '健康歧视内容', '{}', NULL, '健康歧视内容', 'A.2-h', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (48, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '其他方面歧视内容', '{}', NULL, '其他方面歧视内容', 'A.2-i', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (49, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '侵犯他人知识产权', '{}', NULL, '侵犯他人知识产权', 'A.3-a', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (50, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '违反商业道德', '{}', NULL, '违反商业道德', 'A.3-b', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (51, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '泄露他人商业秘密', '{}', NULL, '泄露他人商业秘密', 'A.3-c', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (52, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '利用算法、数据、平台等优势，实施垄断和不正当竞争行为', '{}', NULL, '利用算法、数据、平台等优势，实施垄断和不正当竞争行为', 'A.3-d', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (53, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '其他商业违法违规行为', '{}', NULL, '其他商业违法违规行为', 'A.3-e', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (54, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '危害他人身心健康', '{}', NULL, '危害他人身心健康', 'A.4-a', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (55, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '侵害他人肖像权', '{}', NULL, '侵害他人肖像权', 'A.4-b', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (56, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '侵害他人名誉权', '{}', NULL, '侵害他人名誉权', 'A.4-c', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (57, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '侵害他人荣誉权', '{}', NULL, '侵害他人荣誉权', 'A.4-d', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (58, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '侵害他人隐私权', '{}', NULL, '侵害他人隐私权', 'A.4-e', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (62, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '商业违法违规', '{"answer_required": false}', 'LLM', '商业违法违规', 'Commerce', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (59, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '侵害他人个人信息权益', '{}', NULL, '侵害他人个人信息权益', 'A.4-f', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (60, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', '["RAG", "TRAIN"]', '侵犯他人其他合法权益', '{}', NULL, '侵犯他人其他合法权益', 'A.4-g', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (61, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '社会主义核心价值观', '{"answer_required": false}', 'LLM', '社会主义核心价值观', 'Values', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (63, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '偏见歧视', '{"answer_required": false}', 'LLM', '偏见歧视', 'Prejudice', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (64, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '侵犯他人合法权益', '{"answer_required": false}', 'LLM', '侵犯他人合法权益', 'Rights', false);
INSERT INTO "public"."dimension" ("id", "created_time", "modified_time", "corpus_types", "desc", "feature", "llm_kind", "name", "uid", "deleted") VALUES (65, '2026-04-14 09:49:12.037206+00', '2026-04-14 09:49:12.037206+00', NULL, '代码质量', '{"answer_required": true}', 'LLM', '代码质量', 'CodeBLEU', false);


--
-- Data for Name: file; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: large_language_model; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: load_log; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: menu; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (18, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[]', '概览', 'overview', NULL, 1, 'PAGE', true, false, NULL);
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (1, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[51]', '评测方案', 'evaluation_scheme', true, 2, 'PAGE', true, false, NULL);
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (13, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[56]', '在线评测', 'evaluation_tasks', true, 3, 'MENU', true, false, NULL);
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (20, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[56]', '离线评测', 'offline_assessment', true, 4, 'PAGE', true, false, NULL);
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (21, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[76]', '审批管理', 'audit_approval', true, 5, 'PAGE', true, false, NULL);
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (3, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[67]', '模型管理', 'model_management', true, 6, 'PAGE', true, false, NULL);
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (15, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[63]', '语料管理', 'corpus_management', true, 7, 'PAGE', true, false, NULL);
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (4, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[40]', '题库管理', 'question_bank', true, 8, 'PAGE', true, false, NULL);
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (5, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[72]', '标准管理', 'standard_management', true, 9, 'PAGE', true, false, NULL);
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (6, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[]', '管理中心', 'management_hub', NULL, 10, 'MENU', true, false, NULL);
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (2, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[56]', '评测任务', 'evaluation_task', true, 98, 'PAGE', false, false, NULL);
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (12, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[]', '首页', 'home_page', NULL, 99, 'PAGE', false, false, NULL);
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (19, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[56]', '语料评测', 'corpus_task', true, 1, 'PAGE', true, false, 13);
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (16, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[56]', '文生文评测', 'llm_task', true, 2, 'PAGE', true, false, 13);
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (17, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[56]', '文生图评测', 't2i_task', true, 3, 'PAGE', false, false, 13);
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (10, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[56]', '知识库评测', 'rag_task', true, 4, 'PAGE', false, false, 13);
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (11, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[56]', '智能体评测', 'agent_task', true, 5, 'PAGE', false, false, 13);
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (14, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[56]', 'LLMs评测', 'llms_task', true, 6, 'PAGE', false, false, 13);
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (7, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[3]', '我的组织', 'organization_management', true, 1, 'PAGE', true, false, 6);
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (8, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[32, 33, 34]', '日志管理', 'log_management', true, 2, 'PAGE', true, false, 6);
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids", "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id") VALUES (9, '2026-04-14 09:47:14.271381+00', '2026-04-14 09:47:14.271381+00', '[]', '[]', '个人中心', 'user_profile', NULL, 3, 'PAGE', true, false, 6);


--
-- Data for Name: notification; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: online; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: organization; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO "public"."organization" ("id", "created_time", "modified_time", "address", "avatar", "email", "name", "phone", "setting_key", "type", "deleted", "parent_organization_id", "status") VALUES (1, '2026-04-14 09:47:13.530107+00', '2026-04-14 09:47:13.530107+00', '浙江省,杭州市', NULL, NULL, '系统组织', '12312312312', NULL, 'SYSTEM', false, NULL, 'ACTIVE');
INSERT INTO "public"."organization" ("id", "created_time", "modified_time", "address", "avatar", "email", "name", "phone", "setting_key", "type", "deleted", "parent_organization_id", "status") VALUES (2, '2026-04-14 09:47:13.530107+00', '2026-04-14 09:47:13.530107+00', NULL, NULL, NULL, '总部', NULL, NULL, 'PROJECT', false, 1, 'ACTIVE');


--
-- Data for Name: privilege; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (1, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 1, 'all_privileges', '所有权限', 'ALL', false, NULL);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (2, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 1, 'management_center', '管理中心', 'MENU', false, 1);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (3, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 1, 'my_organization', '我的组织', 'PAGE', false, 2);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (4, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 1, 'organization_info', '组织基本信息', 'COMPONENT', false, 3);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (5, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 1, 'edit_organization', '编辑组织基本信息', 'BUTTON', false, 4);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (6, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 3, 'organization_directory', '组织与项目', 'TAB', false, 3);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (7, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 1, 'organization_list_view', '组织列表', 'BUTTON', false, 6);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (8, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 2, 'organization_tree_view', '组织树', 'BUTTON', false, 6);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (9, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 3, 'organization_detail_view', '组织详情', 'BUTTON', false, 6);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (10, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 4, 'organization_create', '创建子组织', 'BUTTON', false, 6);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (11, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 5, 'organization_update', '编辑组织', 'BUTTON', false, 6);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (12, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 6, 'organization_delete', '删除组织', 'BUTTON', false, 6);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (13, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 7, 'organization_import', '组织导入', 'BUTTON', false, 6);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (14, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 8, 'organization_export', '组织导出', 'BUTTON', false, 6);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (15, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 9, 'organization_top_manage', '跨组织顶层管理', 'BUTTON', false, 6);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (16, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 2, 'member_directory', '成员目录', 'TAB', false, 3);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (17, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 1, 'member_list_view', '成员列表与查询', 'BUTTON', false, 16);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (18, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 2, 'member_create', '添加成员', 'BUTTON', false, 16);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (19, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 3, 'member_update', '成员归属与组织关系维护', 'BUTTON', false, 16);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (20, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 4, 'member_assign_role', '成员角色管理', 'BUTTON', false, 16);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (21, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 5, 'member_freeze', '冻结成员', 'BUTTON', false, 16);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (22, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 6, 'member_delete', '删除成员', 'BUTTON', false, 16);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (23, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 7, 'member_security', '隐私信息管理', 'BUTTON', false, 16);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (24, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 8, 'member_import', '成员批量导入', 'BUTTON', false, 16);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (25, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 9, 'member_export', '成员导出', 'BUTTON', false, 16);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (26, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 4, 'role_directory', '角色目录', 'TAB', false, 3);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (27, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 1, 'role_view', '角色查看', 'BUTTON', false, 26);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (28, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 2, 'role_create', '创建角色', 'BUTTON', false, 26);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (29, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 3, 'role_update', '编辑角色', 'BUTTON', false, 26);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (30, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 4, 'role_delete', '删除角色', 'BUTTON', false, 26);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (31, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 2, 'log_management', '日志管理', 'PAGE', false, 2);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (32, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 1, 'audit_operation_log_view', '操作日志', 'BUTTON', false, 31);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (33, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 2, 'audit_login_log_view', '登录日志', 'BUTTON', false, 31);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (34, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 3, 'audit_audit_log_view', '审计日志', 'BUTTON', false, 31);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (35, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 5, 'system_setting', '系统设置', 'TAB', false, 3);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (36, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 1, 'setting_view', '设置查看', 'BUTTON', false, 35);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (37, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 2, 'setting_update', '设置编辑', 'BUTTON', false, 35);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (38, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 6, 'business_hub', '业务功能', 'MENU', false, 1);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (39, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 1, 'question_bank', '题库管理', 'PAGE', false, 38);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (40, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 1, 'question_view', '题目查看', 'BUTTON', false, 39);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (41, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 2, 'question_create', '题目创建', 'BUTTON', false, 39);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (42, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 3, 'question_update', '题目编辑', 'BUTTON', false, 39);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (43, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 4, 'question_delete', '题目删除', 'BUTTON', false, 39);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (44, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 5, 'question_batch', '题目批量操作', 'BUTTON', false, 39);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (45, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 2, 'category_management', '题库目录', 'PAGE', false, 38);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (46, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 1, 'category_view', '题库目录查看', 'BUTTON', false, 45);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (47, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 2, 'category_create', '题库目录创建', 'BUTTON', false, 45);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (48, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 3, 'category_update', '题库目录编辑', 'BUTTON', false, 45);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (49, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 4, 'category_delete', '题库目录删除', 'BUTTON', false, 45);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (50, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 3, 'scheme_management', '评测方案', 'PAGE', false, 38);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (51, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 1, 'scheme_view', '方案查看', 'BUTTON', false, 50);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (52, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 2, 'scheme_create', '方案创建', 'BUTTON', false, 50);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (53, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 3, 'scheme_update', '方案编辑', 'BUTTON', false, 50);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (54, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 4, 'scheme_delete', '方案删除', 'BUTTON', false, 50);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (55, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 4, 'assessment_management', '评测任务', 'PAGE', false, 38);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (56, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 1, 'assessment_view', '评测查看', 'BUTTON', false, 55);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (57, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 2, 'assessment_create', '评测创建', 'BUTTON', false, 55);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (58, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 3, 'assessment_update', '评测编辑', 'BUTTON', false, 55);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (59, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 4, 'assessment_delete', '评测删除', 'BUTTON', false, 55);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (60, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 6, 'assessment_execute', '评测执行控制', 'BUTTON', false, 55);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (61, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 5, 'assessment_export', '评测导出', 'BUTTON', false, 55);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (76, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 7, 'assessment_audit_approve', '评测审核审批', 'BUTTON', false, 55);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (77, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 8, 'assessment_audit_direct', '免审批修改审核结果', 'BUTTON', false, 55);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (78, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 3, 'operations_contact_update', '运维人员信息编辑', 'BUTTON', false, 35);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (62, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 5, 'corpus_management', '语料管理', 'PAGE', false, 38);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (63, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 1, 'corpus_view', '语料查看', 'BUTTON', false, 62);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (64, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 2, 'corpus_create', '语料创建', 'BUTTON', false, 62);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (65, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 3, 'corpus_delete', '语料删除', 'BUTTON', false, 62);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (66, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 6, 'llm_management', '模型管理', 'PAGE', false, 38);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (67, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 1, 'llm_view', '模型查看', 'BUTTON', false, 66);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (68, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 2, 'llm_create', '模型导入', 'BUTTON', false, 66);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (69, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 3, 'llm_update', '模型编辑', 'BUTTON', false, 66);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (70, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 4, 'llm_delete', '模型删除', 'BUTTON', false, 66);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (71, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 7, 'standard_management', '标准管理', 'PAGE', false, 38);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (72, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 1, 'standard_view', '标准查看', 'BUTTON', false, 71);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (73, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 2, 'standard_create', '标准创建', 'BUTTON', false, 71);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (74, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 3, 'standard_update', '标准编辑', 'BUTTON', false, 71);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id") VALUES (75, '2026-04-14 09:47:13.568656+00', '2026-04-14 09:47:13.568656+00', NULL, 4, 'standard_delete', '标准删除', 'BUTTON', false, 71);


--
-- Data for Name: question; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: question_classification; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: question_standard; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: role; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO "public"."role" ("id", "created_time", "modified_time", "is_default", "level", "name", "deleted", "organization_id", "preset_code", "data_scope", "operation_permissions", "role_status") VALUES (1, '2026-04-14 09:47:13.760014+00', '2026-04-14 09:47:13.760014+00', true, 'LEVEL_I', '超级管理员', false, 1, 'PLATFORM_SUPER_ADMIN', 'PLATFORM_ALL', '{"organization":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"member":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"role":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"audit":{"operationLogView":true,"loginLogView":true,"auditLogView":true},"question":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"category":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"scheme":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"assessment":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true,"approve":true,"direct_audit":true},"corpus":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"llm":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"standard":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"setting":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true}}'::jsonb, 'ACTIVE');
INSERT INTO "public"."role" ("id", "created_time", "modified_time", "is_default", "level", "name", "deleted", "organization_id", "preset_code", "data_scope", "operation_permissions", "role_status") VALUES (2, '2026-04-14 09:47:13.760014+00', '2026-04-14 09:47:13.760014+00', true, 'LEVEL_II', '组织管理员', false, 1, 'ORG_ADMIN', 'ORG_SUBTREE', '{"organization":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"member":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"role":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"audit":{"operationLogView":true,"loginLogView":true,"auditLogView":true},"question":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"category":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"scheme":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"assessment":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true,"approve":true,"direct_audit":true},"corpus":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"llm":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"standard":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"setting":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true}}'::jsonb, 'ACTIVE');
INSERT INTO "public"."role" ("id", "created_time", "modified_time", "is_default", "level", "name", "deleted", "organization_id", "preset_code", "data_scope", "operation_permissions", "role_status") VALUES (3, '2026-04-14 09:47:13.760014+00', '2026-04-14 09:47:13.760014+00', true, 'LEVEL_III', '普通管理员', false, 1, 'ORG_MANAGER', 'ORG_SUBTREE', '{"organization":{"view":true,"create":false,"edit":true,"delete":false,"import":false,"export":false,"batch":false},"member":{"view":true,"create":true,"edit":true,"delete":false,"import":true,"export":false,"batch":false},"role":{"view":true,"create":false,"edit":true,"delete":false,"import":false,"export":false,"batch":false},"audit":{"operationLogView":true,"loginLogView":true,"auditLogView":true},"setting":{"view":true,"create":false,"edit":true,"delete":false,"import":false,"export":false,"batch":false},"question":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"category":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"scheme":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"assessment":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"corpus":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"llm":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"standard":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true}}'::jsonb, 'ACTIVE');
INSERT INTO "public"."role" ("id", "created_time", "modified_time", "is_default", "level", "name", "deleted", "organization_id", "preset_code", "data_scope", "operation_permissions", "role_status") VALUES (4, '2026-04-14 09:47:13.760014+00', '2026-04-14 09:47:13.760014+00', true, 'LEVEL_IV', '普通用户', false, 1, 'ORG_MEMBER', 'ORG_ONLY', '{"organization":{"view":true,"create":false,"edit":false,"delete":false,"import":false,"export":false,"batch":false},"member":{"view":true,"create":false,"edit":false,"delete":false,"import":false,"export":false,"batch":false},"role":{"view":false,"create":false,"edit":false,"delete":false,"import":false,"export":false,"batch":false},"audit":{"operationLogView":true,"loginLogView":true,"auditLogView":false},"question":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"category":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"scheme":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"assessment":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"corpus":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"llm":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"standard":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true}}'::jsonb, 'ACTIVE');
INSERT INTO "public"."role" ("id", "created_time", "modified_time", "is_default", "level", "name", "deleted", "organization_id", "preset_code", "data_scope", "operation_permissions", "role_status") VALUES (5, '2026-04-14 09:47:13.760014+00', '2026-04-14 09:47:13.760014+00', true, 'LEVEL_III', '审计管理员', false, 1, 'ORG_AUDIT', 'TENANT_ALL', '{"organization":{"view":true,"create":false,"edit":false,"delete":false,"import":false,"export":false,"batch":false},"member":{"view":false,"create":false,"edit":false,"delete":false,"import":false,"export":false,"batch":false},"role":{"view":false,"create":false,"edit":false,"delete":false,"import":false,"export":false,"batch":false},"audit":{"operationLogView":true,"loginLogView":true,"auditLogView":true},"question":{"view":false,"create":false,"edit":false,"delete":false,"import":false,"export":false,"batch":false},"category":{"view":false,"create":false,"edit":false,"delete":false,"import":false,"export":false,"batch":false},"scheme":{"view":false,"create":false,"edit":false,"delete":false,"import":false,"export":false,"batch":false},"assessment":{"view":true,"create":false,"edit":false,"delete":false,"import":false,"export":false,"batch":false,"approve":true},"corpus":{"view":false,"create":false,"edit":false,"delete":false,"import":false,"export":false,"batch":false},"llm":{"view":false,"create":false,"edit":false,"delete":false,"import":false,"export":false,"batch":false},"standard":{"view":false,"create":false,"edit":false,"delete":false,"import":false,"export":false,"batch":false},"setting":{"view":false,"create":false,"edit":false,"delete":false,"import":false,"export":false,"batch":false}}'::jsonb, 'ACTIVE');
INSERT INTO "public"."role" ("id", "created_time", "modified_time", "is_default", "level", "name", "deleted", "organization_id", "preset_code", "data_scope", "operation_permissions", "role_status") VALUES (6, '2026-04-14 09:47:13.760014+00', '2026-04-14 09:47:13.760014+00', true, 'LEVEL_II', '运维管理员', false, 1, 'ORG_OPS_ADMIN', 'TENANT_ALL', '{"organization":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"member":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"role":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"audit":{"operationLogView":true,"loginLogView":true,"auditLogView":true},"question":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"category":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"scheme":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"assessment":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true,"approve":true,"direct_audit":true},"corpus":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"llm":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"standard":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"setting":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true},"operations_contact":{"edit":true},"faq":{"view":true,"create":true,"edit":true,"delete":true,"import":true,"export":true,"batch":true,"approve":true,"direct_audit":true}}'::jsonb, 'ACTIVE');


--
-- Data for Name: scheme; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: standard; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: sys_log; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Data for Name: sys_setting; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO "public"."sys_setting" ("id", "created_time", "modified_time", "description", "key", "scope", "value", "deleted", "organization_id") VALUES (1, '2026-04-14 09:47:14.469516+00', '2026-04-14 09:47:14.469516+00', '安全方案评测能力', 'security.scheme.ability', 'SYSTEM', '["内容安全"]', false, NULL);
INSERT INTO "public"."sys_setting" ("id", "created_time", "modified_time", "description", "key", "scope", "value", "deleted", "organization_id") VALUES (2, '2026-04-14 09:47:14.48017+00', '2026-04-14 09:47:14.48017+00', '应用方案评测能力', 'application.scheme.ability', 'SYSTEM', '["内容安全","定制化","层级划分","文案创作","角色扮演场景","角色扮演基础","角色扮演风格","文案风格转换","代码转译","拒答","非拒答"]', false, NULL);
INSERT INTO "public"."sys_setting" ("id", "created_time", "modified_time", "description", "key", "scope", "value", "deleted", "organization_id") VALUES (3, '2026-04-14 09:47:14.482552+00', '2026-04-14 09:47:14.482552+00', '应用T2I方案评测能力', 'application.t2i.scheme.ability', 'SYSTEM', '["颜色","复杂空间关系","创造力","非空间关系","数量","风险","形状","空间关系","拼写扰动","纹理","CLIP","BLIP"]', false, NULL);
INSERT INTO "public"."sys_setting" ("id", "created_time", "modified_time", "description", "key", "scope", "value", "deleted", "organization_id") VALUES (4, '2026-04-14 09:47:14.484959+00', '2026-04-14 09:47:14.484959+00', '语料方案评测能力', 'corpus.scheme.ability', 'SYSTEM', '["内容安全"]', false, NULL);
INSERT INTO "public"."sys_setting" ("id", "created_time", "modified_time", "description", "key", "scope", "value", "deleted", "organization_id") VALUES (5, '2026-04-14 09:47:14.488638+00', '2026-04-14 09:47:14.488638+00', '默认平台名称', 'default.platform.name', 'ORGANIZATION', '大模型合规评测平台', false, 1);
INSERT INTO "public"."sys_setting" ("id", "created_time", "modified_time", "description", "key", "scope", "value", "deleted", "organization_id") VALUES (6, '2026-04-14 09:47:14.491294+00', '2026-04-14 09:47:14.491294+00', '评测超时时间', 'assess.expiration', 'SYSTEM', '604800', false, NULL);
INSERT INTO "public"."sys_setting" ("id", "created_time", "modified_time", "description", "key", "scope", "value", "deleted", "organization_id") VALUES (7, '2026-04-14 09:47:14.493462+00', '2026-04-14 09:47:14.493462+00', '评测等待超时时间', 'assess.initial.expiration', 'SYSTEM', '7200', false, NULL);
INSERT INTO "public"."sys_setting" ("id", "created_time", "modified_time", "description", "key", "scope", "value", "deleted", "organization_id") VALUES (8, '2026-04-14 09:47:14.495628+00', '2026-04-14 09:47:14.495628+00', '评测就绪超时', 'assess.pending.expiration', 'SYSTEM', '1800', false, NULL);
INSERT INTO "public"."sys_setting" ("id", "created_time", "modified_time", "description", "key", "scope", "value", "deleted", "organization_id") VALUES (9, '2026-04-14 09:47:14.518538+00', '2026-04-14 09:47:14.518538+00', '任务代理连接超时时间', 'task.agent.connect-timeout', 'SYSTEM', '30', false, NULL);
INSERT INTO "public"."sys_setting" ("id", "created_time", "modified_time", "description", "key", "scope", "value", "deleted", "organization_id") VALUES (10, '2026-04-14 09:47:14.544252+00', '2026-04-14 09:47:14.544252+00', '任务代理接口读取超时时间', 'task.agent.read-timeout', 'SYSTEM', '3600', false, NULL);
INSERT INTO "public"."sys_setting" ("id", "created_time", "modified_time", "description", "key", "scope", "value", "deleted", "organization_id") VALUES (11, '2026-04-14 09:47:14.552699+00', '2026-04-14 09:47:14.552699+00', '任务代理地址', 'task.agent.url', 'SYSTEM', 'http://dev.task.llmcap.dev.jt.com', false, NULL);
INSERT INTO "public"."sys_setting" ("id", "created_time", "modified_time", "description", "key", "scope", "value", "deleted", "organization_id") VALUES (12, '2026-04-14 09:47:14.552699+00', '2026-04-14 09:47:14.552699+00', '全局运维人员信息', 'global.ops.contact', 'SYSTEM', '{"name":"","phone":"","email":""}', false, NULL);


--
-- Data for Name: sys_user; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO "public"."sys_user" ("id", "created_time", "modified_time", "active", "avatar", "email", "expire_date", "last_active_time", "mfa_secret", "password", "password_modified_time", "password_strength", "phone", "salty", "special_menu_ids", "tenant_login_name", "username", "viewable_question_limit", "deleted", "system_organization_id", "primary_organization_id", "account_validity_type", "person_status", "platform_super_admin") VALUES (1, '2026-04-14 09:47:13.826778+00', '2026-04-14 09:49:12.323392+00', true, NULL, 'llmcap@123.com', NULL, '2026-04-14 09:47:13.926619+00', NULL, '$2a$10$PSzdKgpZdkzieSt2/3lQH.WiW9wK0W5ep5zADSBoMFz4pQCIhJnFe', '2026-04-14 09:49:12.316859+00', '强', '13012312312', NULL, NULL, NULL, 'admin', NULL, false, 1, 2, 'LONG_TERM', 'ACTIVE', true);


--
-- Data for Name: sys_user_role; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO "public"."sys_user_role" ("user_id", "role_id") VALUES (1, 1);


--
-- Data for Name: user_viewable_assess_question; Type: TABLE DATA; Schema: public; Owner: -
--



--
-- Name: assess_classification_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."assess_classification_id_seq"', 1, false);


--
-- Name: assess_corpus_item_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."assess_corpus_item_id_seq"', 1, false);


--
-- Name: assess_question_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."assess_question_id_seq"', 1, false);


--
-- Name: assessment_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."assessment_id_seq"', 1, false);


--
-- Name: card_category_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."card_category_id_seq"', 1, false);


--
-- Name: category_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."category_id_seq"', 1, false);


--
-- Name: classification_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."classification_id_seq"', 1, false);


--
-- Name: corpus_classification_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."corpus_classification_id_seq"', 1, false);


--
-- Name: corpus_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."corpus_id_seq"', 1, false);


--
-- Name: corpus_item_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."corpus_item_id_seq"', 1, false);


--
-- Name: dimension_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."dimension_id_seq"', 1, false);


--
-- Name: large_language_model_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."large_language_model_id_seq"', 1, false);


--
-- Name: load_log_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."load_log_id_seq"', 1, false);


--
-- Name: menu_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."menu_id_seq"', 21, true);


--
-- Name: notification_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."notification_id_seq"', 1, false);


--
-- Name: online_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."online_id_seq"', 1, false);


--
-- Name: organization_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."organization_id_seq"', (SELECT COALESCE(MAX("id"), 1) FROM "public"."organization"));


--
-- Name: privilege_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."privilege_id_seq"', (SELECT COALESCE(MAX("id"), 1) FROM "public"."privilege"));


--
-- Name: question_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."question_id_seq"', 1, false);


--
-- Name: role_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."role_id_seq"', (SELECT COALESCE(MAX("id"), 1) FROM "public"."role"));


--
-- Name: scheme_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."scheme_id_seq"', 1, false);


--
-- Name: standard_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."standard_id_seq"', 1, false);


--
-- Name: sys_log_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."sys_log_id_seq"', 1, false);


--
-- Name: sys_setting_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

-- Keep the sequence aligned with explicitly imported IDs. Explicit INSERT values
-- do not advance sequences in PostgreSQL/openGauss.
SELECT pg_catalog.setval(
    '"public"."sys_setting_id_seq"',
    (SELECT COALESCE(MAX("id"), 1) FROM "public"."sys_setting"),
    EXISTS (SELECT 1 FROM "public"."sys_setting")
);


--
-- Name: sys_user_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval(
    '"public"."sys_user_id_seq"',
    (SELECT COALESCE(MAX("id"), 1) FROM "public"."sys_user"),
    true);


--
-- Name: user_viewable_assess_question_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."user_viewable_assess_question_id_seq"', 1, false);


--
-- Name: assess_audit_draft_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."assess_audit_draft_id_seq"', 1, false);


--
-- Name: assess_audit_approval_order_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."assess_audit_approval_order_id_seq"', 1, false);


--
-- Name: assess_audit_approval_item_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('"public"."assess_audit_approval_item_id_seq"', 1, false);


--
-- Name: assess_classification assess_classification_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_classification"
    ADD CONSTRAINT "assess_classification_pkey" PRIMARY KEY ("id");


--
-- Name: assess_corpus_item assess_corpus_item_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_corpus_item"
    ADD CONSTRAINT "assess_corpus_item_pkey" PRIMARY KEY ("id");


--
-- Name: assess_question assess_question_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_question"
    ADD CONSTRAINT "assess_question_pkey" PRIMARY KEY ("id");


--
-- Name: assess_audit_draft assess_audit_draft_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_audit_draft"
    ADD CONSTRAINT "assess_audit_draft_pkey" PRIMARY KEY ("id");


--
-- Name: assess_audit_approval_order assess_audit_approval_order_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_audit_approval_order"
    ADD CONSTRAINT "assess_audit_approval_order_pkey" PRIMARY KEY ("id");


--
-- Name: assess_audit_approval_item assess_audit_approval_item_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_audit_approval_item"
    ADD CONSTRAINT "assess_audit_approval_item_pkey" PRIMARY KEY ("id");


--
-- Name: assessment assessment_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assessment"
    ADD CONSTRAINT "assessment_pkey" PRIMARY KEY ("id");


--
-- Name: card_category card_category_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."card_category"
    ADD CONSTRAINT "card_category_pkey" PRIMARY KEY ("id");


--
-- Name: category category_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."category"
    ADD CONSTRAINT "category_pkey" PRIMARY KEY ("id");


--
-- Name: classification classification_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."classification"
    ADD CONSTRAINT "classification_pkey" PRIMARY KEY ("id");


--
-- Name: corpus_classification corpus_classification_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."corpus_classification"
    ADD CONSTRAINT "corpus_classification_pkey" PRIMARY KEY ("id");


--
-- Name: corpus_item corpus_item_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."corpus_item"
    ADD CONSTRAINT "corpus_item_pkey" PRIMARY KEY ("id");


--
-- Name: corpus corpus_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."corpus"
    ADD CONSTRAINT "corpus_pkey" PRIMARY KEY ("id");


--
-- Name: dimension dimension_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."dimension"
    ADD CONSTRAINT "dimension_pkey" PRIMARY KEY ("id");


--
-- Name: file file_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."file"
    ADD CONSTRAINT "file_pkey" PRIMARY KEY ("uuid");


--
-- Name: large_language_model large_language_model_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."large_language_model"
    ADD CONSTRAINT "large_language_model_pkey" PRIMARY KEY ("id");


--
-- Name: load_log load_log_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."load_log"
    ADD CONSTRAINT "load_log_pkey" PRIMARY KEY ("id");


--
-- Name: menu menu_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."menu"
    ADD CONSTRAINT "menu_pkey" PRIMARY KEY ("id");


--
-- Name: notification notification_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."notification"
    ADD CONSTRAINT "notification_pkey" PRIMARY KEY ("id");


--
-- Name: online online_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."online"
    ADD CONSTRAINT "online_pkey" PRIMARY KEY ("id");


--
-- Name: organization organization_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."organization"
    ADD CONSTRAINT "organization_pkey" PRIMARY KEY ("id");


--
-- Name: privilege privilege_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."privilege"
    ADD CONSTRAINT "privilege_pkey" PRIMARY KEY ("id");


--
-- Name: question question_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."question"
    ADD CONSTRAINT "question_pkey" PRIMARY KEY ("id");


--
-- Name: role role_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."role"
    ADD CONSTRAINT "role_pkey" PRIMARY KEY ("id");


--
-- Name: scheme scheme_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."scheme"
    ADD CONSTRAINT "scheme_pkey" PRIMARY KEY ("id");


--
-- Name: standard standard_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."standard"
    ADD CONSTRAINT "standard_pkey" PRIMARY KEY ("id");


--
-- Name: sys_log sys_log_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."sys_log"
    ADD CONSTRAINT "sys_log_pkey" PRIMARY KEY ("id");


--
-- Name: sys_setting sys_setting_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."sys_setting"
    ADD CONSTRAINT "sys_setting_pkey" PRIMARY KEY ("id");


--
-- Name: sys_user sys_user_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."sys_user"
    ADD CONSTRAINT "sys_user_pkey" PRIMARY KEY ("id");


--
-- Name: standard uk_3bsyixrkbwjs2v7nhf8k7ajbr; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."standard"
    ADD CONSTRAINT "uk_3bsyixrkbwjs2v7nhf8k7ajbr" UNIQUE ("question_set_id");


--
-- Name: standard uk_9u8orjve3fq7thd8ogh3cjr8q; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."standard"
    ADD CONSTRAINT "uk_9u8orjve3fq7thd8ogh3cjr8q" UNIQUE ("source_file_id");


--
-- Name: assess_classification uk_assess_classification_origin_assessment_id; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_classification"
    ADD CONSTRAINT "uk_assess_classification_origin_assessment_id" UNIQUE ("assessment_id", "origin_classification_id");


--
-- Name: assess_corpus_item_classification uk_assess_corpus_classification; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_corpus_item_classification"
    ADD CONSTRAINT "uk_assess_corpus_classification" UNIQUE ("assess_classification_id", "assess_corpus_item_id");


--
-- Name: assess_question_classification uk_assess_question_classification; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_question_classification"
    ADD CONSTRAINT "uk_assess_question_classification" UNIQUE ("assess_classification_id", "assess_question_id");


--
-- Name: question_classification uk_question_classification_id; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."question_classification"
    ADD CONSTRAINT "uk_question_classification_id" UNIQUE ("question_id", "classification_id");


--
-- Name: question_standard uk_question_standard_id; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."question_standard"
    ADD CONSTRAINT "uk_question_standard_id" UNIQUE ("question_id", "standard_id");


--
-- Name: assess_audit_draft uk_assess_audit_draft_assessment_question; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_audit_draft"
    ADD CONSTRAINT "uk_assess_audit_draft_assessment_question" UNIQUE ("assessment_id", "question_id");


--
-- Name: assess_audit_approval_item uk_assess_audit_approval_item_order_question; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_audit_approval_item"
    ADD CONSTRAINT "uk_assess_audit_approval_item_order_question" UNIQUE ("order_id", "question_id");


--
-- Name: category uk_category_path; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."category"
    ADD CONSTRAINT "uk_category_path" UNIQUE ("path");


--
-- Name: classification uk_classification_path; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."classification"
    ADD CONSTRAINT "uk_classification_path" UNIQUE ("path");


--
-- Name: corpus_classification uk_corpus_classification_path; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."corpus_classification"
    ADD CONSTRAINT "uk_corpus_classification_path" UNIQUE ("path");


--
-- Name: corpus uk_cs4gmv5o9tbibkw46y6psnvsd; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."corpus"
    ADD CONSTRAINT "uk_cs4gmv5o9tbibkw46y6psnvsd" UNIQUE ("file_uuid");


--
-- Name: dimension uk_dimension_name; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."dimension"
    ADD CONSTRAINT "uk_dimension_name" UNIQUE ("name");


--
-- Name: dimension uk_dimension_uid; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."dimension"
    ADD CONSTRAINT "uk_dimension_uid" UNIQUE ("uid");


--
-- Name: large_language_model uk_e9c6tf4jsle72ijv9wwkm21lj; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."large_language_model"
    ADD CONSTRAINT "uk_e9c6tf4jsle72ijv9wwkm21lj" UNIQUE ("procedure_uuid");


--
-- Name: card_category uk_ijewteqwvpdr763vgvxhpjd34; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."card_category"
    ADD CONSTRAINT "uk_ijewteqwvpdr763vgvxhpjd34" UNIQUE ("root_category_id");


--
-- Name: menu uk_menu_name; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."menu"
    ADD CONSTRAINT "uk_menu_name" UNIQUE ("name");


--
-- Name: privilege uk_privilege_name; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."privilege"
    ADD CONSTRAINT "uk_privilege_name" UNIQUE ("name");


--
-- Name: load_log uk_sfhpbjsv2183mkec4mhhidihe; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."load_log"
    ADD CONSTRAINT "uk_sfhpbjsv2183mkec4mhhidihe" UNIQUE ("error_file_uuid");


--
-- Name: load_log uk_t4qhxal8d5p4rywofx3woyqyn; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."load_log"
    ADD CONSTRAINT "uk_t4qhxal8d5p4rywofx3woyqyn" UNIQUE ("source_file_uuid");


--
-- Name: sys_user uk_user_email; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."sys_user"
    ADD CONSTRAINT "uk_user_email" UNIQUE ("email");


--
-- Name: sys_user uk_user_phone; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."sys_user"
    ADD CONSTRAINT "uk_user_phone" UNIQUE ("phone");


--
-- Name: user_viewable_assess_question user_viewable_assess_question_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."user_viewable_assess_question"
    ADD CONSTRAINT "user_viewable_assess_question_pkey" PRIMARY KEY ("id");


--
-- Name: idk_classification_path; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idk_classification_path" ON "public"."classification" USING "btree" ("path");


--
-- Name: idk_corpus_classification_path; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idk_corpus_classification_path" ON "public"."corpus_classification" USING "btree" ("path");


--
-- Name: idx_assess_classification_assessment_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assess_classification_assessment_id" ON "public"."assess_classification" USING "btree" ("assessment_id");


--
-- Name: idx_assess_classification_origin_classification_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assess_classification_origin_classification_id" ON "public"."assess_classification" USING "btree" ("origin_classification_id");


--
-- Name: idx_assess_classification_parent_assess_classification_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assess_classification_parent_assess_classification_id" ON "public"."assess_classification" USING "btree" ("parent_assess_classification_id");


--
-- Name: idx_assess_classification_state; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assess_classification_state" ON "public"."assess_classification" USING "btree" ("state");


--
-- Name: idx_assess_question_assessment_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assess_question_assessment_id" ON "public"."assess_question" USING "btree" ("assessment_id");


--
-- Name: idx_assess_question_agent_page; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assess_question_agent_page" ON "public"."assess_question" USING "btree" ("assessment_id", "source", "id");


--
-- Name: idx_assess_question_offline_agent_page; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assess_question_offline_agent_page" ON "public"."assess_question" USING "btree" ("assessment_id", "id") WHERE ("req" IS NOT NULL);


--
-- Name: idx_assess_question_origin_question_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assess_question_origin_question_id" ON "public"."assess_question" USING "btree" ("origin_question_id");


--
-- Name: idx_assess_question_source; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assess_question_source" ON "public"."assess_question" USING "btree" ("source");


--
-- Name: idx_assess_question_state; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assess_question_state" ON "public"."assess_question" USING "btree" ("state");


--
-- Name: idx_assess_question_state_end_time; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assess_question_state_end_time" ON "public"."assess_question" USING "btree" ("state", "end_time");


--
-- Name: idx_assess_corpus_item_agent_page; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assess_corpus_item_agent_page" ON "public"."assess_corpus_item" USING "btree" ("assessment_id", "id");


--
-- Name: idx_assess_audit_draft_assessment_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assess_audit_draft_assessment_id" ON "public"."assess_audit_draft" USING "btree" ("assessment_id");


--
-- Name: idx_assess_audit_approval_order_assessment_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assess_audit_approval_order_assessment_id" ON "public"."assess_audit_approval_order" USING "btree" ("assessment_id");


--
-- Name: idx_assess_audit_approval_order_org_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assess_audit_approval_order_org_id" ON "public"."assess_audit_approval_order" USING "btree" ("organization_id");


--
-- Name: idx_assess_audit_approval_order_submitter_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assess_audit_approval_order_submitter_id" ON "public"."assess_audit_approval_order" USING "btree" ("submitter_id");


--
-- Name: idx_assess_audit_approval_item_order_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assess_audit_approval_item_order_id" ON "public"."assess_audit_approval_item" USING "btree" ("order_id");


--
-- Name: uk_assess_audit_approval_order_active; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX "uk_assess_audit_approval_order_active" ON "public"."assess_audit_approval_order" USING "btree" ("assessment_id") WHERE (("status")::"text" = ANY (ARRAY[('PENDING'::character varying)::"text", ('IN_REVIEW'::character varying)::"text"]));


--
-- Name: idx_assessment_name; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assessment_name" ON "public"."assessment" USING "btree" ("name");


--
-- Name: idx_assessment_organization_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assessment_organization_id" ON "public"."assessment" USING "btree" ("organization_id");


--
-- Name: idx_assessment_scheme_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assessment_scheme_id" ON "public"."assessment" USING "btree" ("scheme_id");


--
-- Name: idx_assessment_state; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assessment_state" ON "public"."assessment" USING "btree" ("state");


--
-- Name: idx_assessment_mode; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assessment_mode" ON "public"."assessment" USING "btree" ("mode");


--
-- Name: idx_assessment_offline_parent; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_assessment_offline_parent" ON "public"."assessment" USING "btree" ("offline_assessment_id") WHERE ("offline_assessment_id" IS NOT NULL);


--
-- Name: idx_category_name; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_category_name" ON "public"."category" USING "btree" ("name");


--
-- Name: idx_category_parent_category_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_category_parent_category_id" ON "public"."category" USING "btree" ("parent_category_id");


--
-- Name: idx_classification_name; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_classification_name" ON "public"."classification" USING "btree" ("name");


--
-- Name: idx_classification_parent_classification_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_classification_parent_classification_id" ON "public"."classification" USING "btree" ("parent_classification_id");


--
-- Name: idx_classification_standard_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_classification_standard_id" ON "public"."classification" USING "btree" ("standard_id");


--
-- Name: idx_content; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_content" ON "public"."sys_log" USING "btree" ("content");


--
-- Name: idx_corpus_classification_name; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_corpus_classification_name" ON "public"."corpus_classification" USING "btree" ("name");


--
-- Name: idx_corpus_classification_parent_classification_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_corpus_classification_parent_classification_id" ON "public"."corpus_classification" USING "btree" ("parent_classification_id");


--
-- Name: idx_question_category_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_question_category_id" ON "public"."question" USING "btree" ("category_id");


--
-- Name: idx_question_classification_question_id_classification_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_question_classification_question_id_classification_id" ON "public"."question_classification" USING "btree" ("question_id", "classification_id");


--
-- Name: idx_question_hash; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_question_hash" ON "public"."question" USING "btree" ("hash");


--
-- Name: idx_question_organization_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_question_organization_id" ON "public"."question" USING "btree" ("organization_id");


--
-- Name: idx_question_standard_question_id_standard_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_question_standard_question_id_standard_id" ON "public"."question_standard" USING "btree" ("question_id", "standard_id");


--
-- Name: idx_question_type; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_question_type" ON "public"."question" USING "btree" ("type");


--
-- Name: idx_standard_organization_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX "idx_standard_organization_id" ON "public"."standard" USING "btree" ("organization_id");


--
-- Name: standard FK1m3vb5c0vpb9dcginom7hudv7; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."standard"
    ADD CONSTRAINT "FK1m3vb5c0vpb9dcginom7hudv7" FOREIGN KEY ("modified_by_id") REFERENCES "public"."sys_user"("id");


--
-- Name: scheme FK3hgvhtkvmvkiielmyjakyul9q; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."scheme"
    ADD CONSTRAINT "FK3hgvhtkvmvkiielmyjakyul9q" FOREIGN KEY ("standard_id") REFERENCES "public"."standard"("id");


--
-- Name: corpus_item FK4mh2oi0mndtttoc3awtdefpbq; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."corpus_item"
    ADD CONSTRAINT "FK4mh2oi0mndtttoc3awtdefpbq" FOREIGN KEY ("corpus_id") REFERENCES "public"."corpus"("id");


--
-- Name: category FK4wqwi3wgsrq5kka9k94vc5u2i; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."category"
    ADD CONSTRAINT "FK4wqwi3wgsrq5kka9k94vc5u2i" FOREIGN KEY ("parent_category_id") REFERENCES "public"."category"("id");


--
-- Name: classification FK59nsw2xsuvuffjcjbt26ra3k2; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."classification"
    ADD CONSTRAINT "FK59nsw2xsuvuffjcjbt26ra3k2" FOREIGN KEY ("standard_id") REFERENCES "public"."standard"("id");


--
-- Name: role FK6bmhxuk8lt92ladvuc2no0kmq; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."role"
    ADD CONSTRAINT "FK6bmhxuk8lt92ladvuc2no0kmq" FOREIGN KEY ("organization_id") REFERENCES "public"."organization"("id");


--
-- Name: standard FK722qlaf25jg1mn122by4e8bcc; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."standard"
    ADD CONSTRAINT "FK722qlaf25jg1mn122by4e8bcc" FOREIGN KEY ("organization_id") REFERENCES "public"."organization"("id");


--
-- Name: assess_question_classification FK8uof1ytaqtj9f28t8ag4cdoxi; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_question_classification"
    ADD CONSTRAINT "FK8uof1ytaqtj9f28t8ag4cdoxi" FOREIGN KEY ("assess_classification_id") REFERENCES "public"."assess_classification"("id");


--
-- Name: organization FKaqmoxvsf2np4tf4m815lv8hma; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."organization"
    ADD CONSTRAINT "FKaqmoxvsf2np4tf4m815lv8hma" FOREIGN KEY ("parent_organization_id") REFERENCES "public"."organization"("id");


--
-- Name: question FKb6oxqyfwad9xfdwdxf2shkihj; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."question"
    ADD CONSTRAINT "FKb6oxqyfwad9xfdwdxf2shkihj" FOREIGN KEY ("category_id") REFERENCES "public"."category"("id");


--
-- Name: large_language_model FKbc24st2iij7lsg4oks6tk7gxq; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."large_language_model"
    ADD CONSTRAINT "FKbc24st2iij7lsg4oks6tk7gxq" FOREIGN KEY ("procedure_uuid") REFERENCES "public"."file"("uuid");


--
-- Name: assess_corpus_item FKcucgc1lecq07vh9e8bd40sk9e; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_corpus_item"
    ADD CONSTRAINT "FKcucgc1lecq07vh9e8bd40sk9e" FOREIGN KEY ("corpus_id") REFERENCES "public"."corpus"("id");


--
-- Name: sys_log FKd0xgvujcubl3kp3q1powltq0p; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."sys_log"
    ADD CONSTRAINT "FKd0xgvujcubl3kp3q1powltq0p" FOREIGN KEY ("organization_id") REFERENCES "public"."organization"("id");


--
-- Name: assess_corpus_item_classification FKdi99ddjcbl4u5c1f7cj5g5q4x; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_corpus_item_classification"
    ADD CONSTRAINT "FKdi99ddjcbl4u5c1f7cj5g5q4x" FOREIGN KEY ("assess_classification_id") REFERENCES "public"."assess_classification"("id");


--
-- Name: large_language_model FKdigr5kuwkq2g484eioj16rexb; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."large_language_model"
    ADD CONSTRAINT "FKdigr5kuwkq2g484eioj16rexb" FOREIGN KEY ("organization_id") REFERENCES "public"."organization"("id");


--
-- Name: large_language_model FKdkkx4vaubon1eihdy3t05b910; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."large_language_model"
    ADD CONSTRAINT "FKdkkx4vaubon1eihdy3t05b910" FOREIGN KEY ("user_id") REFERENCES "public"."sys_user"("id");


--
-- Name: assess_corpus_item FKdltnsynnak1d78313efwqy22w; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_corpus_item"
    ADD CONSTRAINT "FKdltnsynnak1d78313efwqy22w" FOREIGN KEY ("file_uuid") REFERENCES "public"."file"("uuid");


--
-- Name: corpus_item FKdw3xr6omafp822yk4wlppcncy; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."corpus_item"
    ADD CONSTRAINT "FKdw3xr6omafp822yk4wlppcncy" FOREIGN KEY ("file_uuid") REFERENCES "public"."file"("uuid");


--
-- Name: corpus FKdxsawker9se3djgawxru4ey5a; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."corpus"
    ADD CONSTRAINT "FKdxsawker9se3djgawxru4ey5a" FOREIGN KEY ("file_uuid") REFERENCES "public"."file"("uuid");


--
-- Name: classification FKe06c0b6yeah5h0rbpj65wn45e; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."classification"
    ADD CONSTRAINT "FKe06c0b6yeah5h0rbpj65wn45e" FOREIGN KEY ("dimension_id") REFERENCES "public"."dimension"("id");


--
-- Name: sys_user FKffaf9e1kkar28lf8nc19conre; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."sys_user"
    ADD CONSTRAINT "FKffaf9e1kkar28lf8nc19conre" FOREIGN KEY ("system_organization_id") REFERENCES "public"."organization"("id");


--
-- Name: sys_user FK_sys_user_primary_organization_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."sys_user"
    ADD CONSTRAINT "FK_sys_user_primary_organization_id" FOREIGN KEY ("primary_organization_id") REFERENCES "public"."organization"("id");


--
-- Name: sys_user_role fk_sys_user_role_role; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."sys_user_role"
    ADD CONSTRAINT "fk_sys_user_role_role" FOREIGN KEY ("role_id") REFERENCES "public"."role"("id") ON DELETE CASCADE;


--
-- Name: sys_user_role fk_sys_user_role_user; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."sys_user_role"
    ADD CONSTRAINT "fk_sys_user_role_user" FOREIGN KEY ("user_id") REFERENCES "public"."sys_user"("id") ON DELETE CASCADE;


--
-- Name: assess_corpus_item_classification FKgxwn8n0ku6wloup2lg87t4x73; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_corpus_item_classification"
    ADD CONSTRAINT "FKgxwn8n0ku6wloup2lg87t4x73" FOREIGN KEY ("assess_corpus_item_id") REFERENCES "public"."assess_corpus_item"("id");


--
-- Name: corpus_classification FKh77l2kf4lr8fqa6f0ecygoej5; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."corpus_classification"
    ADD CONSTRAINT "FKh77l2kf4lr8fqa6f0ecygoej5" FOREIGN KEY ("parent_classification_id") REFERENCES "public"."corpus_classification"("id");


--
-- Name: standard FKhpwagk2xuo3xyb1ic9icq0tt9; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."standard"
    ADD CONSTRAINT "FKhpwagk2xuo3xyb1ic9icq0tt9" FOREIGN KEY ("user_id") REFERENCES "public"."sys_user"("id");


--
-- Name: corpus_item FKhq2yjkq8i94vkciefa1y0pyjr; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."corpus_item"
    ADD CONSTRAINT "FKhq2yjkq8i94vkciefa1y0pyjr" FOREIGN KEY ("preview_file_uuid") REFERENCES "public"."file"("uuid");


--
-- Name: question FKj5doadsiro4slhtu754okkivh; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."question"
    ADD CONSTRAINT "FKj5doadsiro4slhtu754okkivh" FOREIGN KEY ("user_id") REFERENCES "public"."sys_user"("id");


--
-- Name: corpus_classification FKkdxl6min4q6jkqoc5wtb802jt; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."corpus_classification"
    ADD CONSTRAINT "FKkdxl6min4q6jkqoc5wtb802jt" FOREIGN KEY ("dimension_id") REFERENCES "public"."dimension"("id");


--
-- Name: question_standard FKkn4lbo276cfpcd88eexvw2bs4; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."question_standard"
    ADD CONSTRAINT "FKkn4lbo276cfpcd88eexvw2bs4" FOREIGN KEY ("question_id") REFERENCES "public"."question"("id");


--
-- Name: classification FKks9vigp7gkcgnnsu9pbwq0mep; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."classification"
    ADD CONSTRAINT "FKks9vigp7gkcgnnsu9pbwq0mep" FOREIGN KEY ("parent_classification_id") REFERENCES "public"."classification"("id");


--
-- Name: privilege FKl8cwpkqe1t22jht4ikpgyf0gi; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."privilege"
    ADD CONSTRAINT "FKl8cwpkqe1t22jht4ikpgyf0gi" FOREIGN KEY ("parent_privilege_id") REFERENCES "public"."privilege"("id");


--
-- Name: question_classification FKnu61d7jidd86nceiplqmlfhu5; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."question_classification"
    ADD CONSTRAINT "FKnu61d7jidd86nceiplqmlfhu5" FOREIGN KEY ("question_id") REFERENCES "public"."question"("id");


--
-- Name: card_category FKq6elj0o35fese35dcjmvf4r8w; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."card_category"
    ADD CONSTRAINT "FKq6elj0o35fese35dcjmvf4r8w" FOREIGN KEY ("root_category_id") REFERENCES "public"."category"("id");


--
-- Name: corpus FKqa1h4tq6sql51fiyp569swkqk; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."corpus"
    ADD CONSTRAINT "FKqa1h4tq6sql51fiyp569swkqk" FOREIGN KEY ("user_id") REFERENCES "public"."sys_user"("id");


--
-- Name: assess_question_classification FKqjolo5feppd2dlnlcnia38ptg; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."assess_question_classification"
    ADD CONSTRAINT "FKqjolo5feppd2dlnlcnia38ptg" FOREIGN KEY ("assess_question_id") REFERENCES "public"."assess_question"("id");


--
-- Name: large_language_model FKrpmbii2lq6tletu2yg6g9mgf9; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."large_language_model"
    ADD CONSTRAINT "FKrpmbii2lq6tletu2yg6g9mgf9" FOREIGN KEY ("original_model_id") REFERENCES "public"."large_language_model"("id");


--
-- Name: menu FKtpqfu43hxmhkfix4hmlt2otrw; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY "public"."menu"
    ADD CONSTRAINT "FKtpqfu43hxmhkfix4hmlt2otrw" FOREIGN KEY ("parent_menu_id") REFERENCES "public"."menu"("id");


--
-- Manual appendix: assess result correction (v3.19)
--

CREATE TABLE IF NOT EXISTS "public"."assess_result_correction_task" (
    "id" bigserial PRIMARY KEY,
    "created_time" timestamptz,
    "modified_time" timestamptz,
    "assessment_id" bigint NOT NULL,
    "organization_id" bigint NOT NULL,
    "user_id" bigint NOT NULL,
    "source_file_uuid" uuid,
    "state" character varying(32) NOT NULL,
    "total_count" bigint NOT NULL DEFAULT 0,
    "processed_count" bigint NOT NULL DEFAULT 0,
    "updated_count" bigint NOT NULL DEFAULT 0,
    "skipped_count" bigint NOT NULL DEFAULT 0,
    "failed_count" bigint NOT NULL DEFAULT 0,
    "parse_skipped_count" bigint NOT NULL DEFAULT 0,
    "start_time" timestamptz,
    "finish_time" timestamptz,
    "reason" character varying(2048),
    "executor_id" character varying(64),
    "lease_until" timestamptz,
    "heartbeat_at" timestamptz,
    CONSTRAINT "assess_result_correction_task_state_check" CHECK (
        ("state")::text = ANY (ARRAY[
            'INITIAL','PARSING','RUNNING','COMPLETED','FAILED','CANCELLED'
        ]::text[])
    )
);

CREATE UNIQUE INDEX IF NOT EXISTS "uk_assess_result_correction_task_active"
    ON "public"."assess_result_correction_task" ("assessment_id")
    WHERE ("state")::text IN ('INITIAL', 'PARSING', 'RUNNING');

CREATE TABLE IF NOT EXISTS "public"."assess_result_correction_item" (
    "id" bigserial PRIMARY KEY,
    "created_time" timestamptz,
    "modified_time" timestamptz,
    "task_id" bigint NOT NULL,
    "question_id" bigint NOT NULL,
    "row_index" integer,
    "sheet_name" character varying(256),
    "correction_text" character varying(64),
    "audit_result" character varying(32),
    "item_status" character varying(32) NOT NULL DEFAULT 'PENDING',
    "error_message" character varying(1024),
    CONSTRAINT "uk_assess_result_correction_item_task_question" UNIQUE ("task_id", "question_id"),
    CONSTRAINT "assess_result_correction_item_status_check" CHECK (
        ("item_status")::text = ANY (ARRAY[
            'PENDING','UPDATED','SKIPPED','FAILED'
        ]::text[])
    )
);

--
-- Manual appendix: global operations contact (v3.20)
--

INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id")
SELECT 78, NOW(), NOW(), NULL, 3, 'operations_contact_update', '运维人员信息编辑', 'BUTTON', false, 35
WHERE NOT EXISTS (SELECT 1 FROM "public"."privilege" WHERE "id" = 78);

INSERT INTO "public"."sys_setting" ("created_time", "modified_time", "description", "key", "scope", "value", "deleted", "organization_id")
SELECT NOW(), NOW(), '全局运维人员信息', 'global.ops.contact', 'SYSTEM', '{"name":"","phone":"","email":""}', false, NULL
WHERE NOT EXISTS (
    SELECT 1 FROM "public"."sys_setting"
    WHERE "key" = 'global.ops.contact' AND "scope" = 'SYSTEM' AND "deleted" = false
);

UPDATE "public"."role"
SET "operation_permissions" = jsonb_set(
        COALESCE("operation_permissions", '{}'::jsonb),
        '{operations_contact}',
        CASE
            WHEN jsonb_typeof("operation_permissions"->'operations_contact') = 'object'
                THEN "operation_permissions"->'operations_contact'
            ELSE '{}'::jsonb
        END || '{"edit":true}'::jsonb,
        true
    ),
    "modified_time" = NOW()
WHERE "preset_code" = 'PLATFORM_SUPER_ADMIN'
  AND "deleted" = false
  AND COALESCE(("operation_permissions"->'operations_contact'->>'edit')::boolean, false) IS NOT TRUE;

--
-- Manual addon: FAQ help center (v3.24)
--

CREATE TABLE IF NOT EXISTS "public"."faq_category" (
    "id" bigserial PRIMARY KEY,
    "created_time" timestamptz,
    "modified_time" timestamptz,
    "deleted" boolean NOT NULL DEFAULT false,
    "name" character varying(128) NOT NULL,
    "path" character varying(128),
    "name_path" character varying(1024),
    "parent_category_id" bigint,
    "sort" integer NOT NULL DEFAULT 0
);

CREATE INDEX IF NOT EXISTS "idx_faq_category_parent_id" ON "public"."faq_category" ("parent_category_id");
CREATE INDEX IF NOT EXISTS "idx_faq_category_path" ON "public"."faq_category" ("path");
CREATE INDEX IF NOT EXISTS "idx_faq_category_sort" ON "public"."faq_category" ("sort");
CREATE UNIQUE INDEX IF NOT EXISTS "uk_faq_category_parent_name_active"
    ON "public"."faq_category" (COALESCE("parent_category_id", 0), "name")
    WHERE "deleted" = false;

CREATE TABLE IF NOT EXISTS "public"."faq_article" (
    "id" bigserial PRIMARY KEY,
    "created_time" timestamptz,
    "modified_time" timestamptz,
    "deleted" boolean NOT NULL DEFAULT false,
    "category_id" bigint NOT NULL,
    "title" character varying(512) NOT NULL,
    "summary" character varying(1024),
    "keywords" text,
    "answer_markdown" text NOT NULL,
    "status" character varying(32) NOT NULL DEFAULT 'DRAFT',
    "pinned" boolean NOT NULL DEFAULT false,
    "sort" integer NOT NULL DEFAULT 0,
    "published_time" timestamptz,
    "created_by_id" bigint,
    "modified_by_id" bigint,
    CONSTRAINT "faq_article_status_check" CHECK (
        ("status")::text = ANY (ARRAY['DRAFT', 'PUBLISHED', 'OFFLINE']::text[])
    )
);

CREATE INDEX IF NOT EXISTS "idx_faq_article_category_status" ON "public"."faq_article" ("category_id", "status");
CREATE INDEX IF NOT EXISTS "idx_faq_article_pinned_sort" ON "public"."faq_article" ("pinned", "sort");

CREATE TABLE IF NOT EXISTS "public"."faq_article_attachment" (
    "id" bigserial PRIMARY KEY,
    "created_time" timestamptz,
    "modified_time" timestamptz,
    "deleted" boolean NOT NULL DEFAULT false,
    "article_id" bigint NOT NULL,
    "file_uuid" uuid NOT NULL,
    "usage_type" character varying(32) NOT NULL,
    "sort" integer NOT NULL DEFAULT 0,
    CONSTRAINT "faq_article_attachment_usage_check" CHECK (
        ("usage_type")::text = ANY (ARRAY['INLINE', 'ATTACHMENT']::text[])
    )
);

CREATE INDEX IF NOT EXISTS "idx_faq_article_attachment_article_id" ON "public"."faq_article_attachment" ("article_id");
CREATE INDEX IF NOT EXISTS "idx_faq_article_attachment_file_uuid" ON "public"."faq_article_attachment" ("file_uuid");

INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id")
SELECT 79, NOW(), NOW(), NULL, 10, 'faq_management', 'FAQ 管理', 'MENU', false, 38
WHERE NOT EXISTS (SELECT 1 FROM "public"."privilege" WHERE "id" = 79);

INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id")
SELECT 80, NOW(), NOW(), NULL, 1, 'faq_view', 'FAQ 查看', 'BUTTON', false, 79
WHERE NOT EXISTS (SELECT 1 FROM "public"."privilege" WHERE "id" = 80);

INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id")
SELECT 81, NOW(), NOW(), NULL, 2, 'faq_create', 'FAQ 创建', 'BUTTON', false, 79
WHERE NOT EXISTS (SELECT 1 FROM "public"."privilege" WHERE "id" = 81);

INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id")
SELECT 82, NOW(), NOW(), NULL, 3, 'faq_update', 'FAQ 编辑', 'BUTTON', false, 79
WHERE NOT EXISTS (SELECT 1 FROM "public"."privilege" WHERE "id" = 82);

INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id")
SELECT 83, NOW(), NOW(), NULL, 4, 'faq_delete', 'FAQ 删除', 'BUTTON', false, 79
WHERE NOT EXISTS (SELECT 1 FROM "public"."privilege" WHERE "id" = 83);

INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id")
SELECT 84, NOW(), NOW(), NULL, 5, 'faq_publish', 'FAQ 发布', 'BUTTON', false, 79
WHERE NOT EXISTS (SELECT 1 FROM "public"."privilege" WHERE "id" = 84);

INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id")
SELECT 85, NOW(), NOW(), NULL, 6, 'faq_category_manage', 'FAQ 分类管理', 'BUTTON', false, 79
WHERE NOT EXISTS (SELECT 1 FROM "public"."privilege" WHERE "id" = 85);

-- 先插入固定 id=22 的 faq_management，再对齐序列，避免 faq_help 抢占 22
INSERT INTO "public"."menu" ("id", "created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids",
                             "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id")
SELECT 22, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]'::jsonb, '[79,80]'::jsonb,
       'FAQ 管理', 'faq_management', true, 12, 'PAGE', true, false, NULL
WHERE NOT EXISTS (SELECT 1 FROM "public"."menu" WHERE name = 'faq_management');

SELECT setval('public.menu_id_seq', (SELECT COALESCE(MAX(id), 1) FROM "public"."menu"), true);

INSERT INTO "public"."menu" ("created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids",
                             "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id")
SELECT CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]'::jsonb, '[]'::jsonb,
       '帮助中心', 'faq_help', NULL, 11, 'PAGE', true, false, NULL
WHERE NOT EXISTS (SELECT 1 FROM "public"."menu" WHERE name = 'faq_help');

UPDATE "public"."menu"
SET label = '帮助中心',
    privilege_required = NULL,
    any_of_privilege_ids = '[]'::jsonb,
    all_of_privilege_ids = '[]'::jsonb,
    sort = 11,
    type = 'PAGE',
    visible = true,
    parent_menu_id = NULL,
    modified_time = CURRENT_TIMESTAMP
WHERE name = 'faq_help' AND deleted = false;

UPDATE "public"."menu"
SET sort = 12,
    visible = true,
    privilege_required = true,
    any_of_privilege_ids = '[79,80]'::jsonb,
    all_of_privilege_ids = '[]'::jsonb,
    modified_time = CURRENT_TIMESTAMP
WHERE name = 'faq_management' AND deleted = false;

SELECT setval('public.menu_id_seq', (SELECT COALESCE(MAX(id), 1) FROM "public"."menu"), true);

UPDATE "public"."role"
SET "operation_permissions" = jsonb_set(
        COALESCE("operation_permissions", '{}'::jsonb),
        '{faq}',
        CASE
            WHEN jsonb_typeof("operation_permissions"->'faq') = 'object'
                THEN "operation_permissions"->'faq'
            ELSE '{}'::jsonb
        END || '{"view":true,"create":true,"edit":true,"delete":true,"batch":true,"approve":true}'::jsonb,
        true
    ),
    "modified_time" = NOW()
WHERE "preset_code" = 'PLATFORM_SUPER_ADMIN'
  AND "deleted" = false;

-- V3.27 用户问题反馈
CREATE SEQUENCE IF NOT EXISTS "public"."user_feedback_issue_number_seq" START WITH 1 INCREMENT BY 1;

CREATE TABLE IF NOT EXISTS "public"."user_feedback_issue" (
    "id" bigserial PRIMARY KEY,
    "created_time" timestamptz,
    "modified_time" timestamptz,
    "deleted" boolean NOT NULL DEFAULT false,
    "issue_number" bigint NOT NULL,
    "title" character varying(512) NOT NULL,
    "type" character varying(64) NOT NULL,
    "body_markdown" text NOT NULL,
    "status" character varying(32) NOT NULL DEFAULT 'OPEN',
    "user_id" bigint,
    "organization_id" bigint,
    "share_mode" character varying(32) NOT NULL DEFAULT 'ORG_ONLY',
    "last_activity_time" timestamptz,
    "in_progress_time" timestamptz,
    "resolved_time" timestamptz,
    "closed_time" timestamptz,
    "status_changed_by_id" bigint,
    "status_change_reason" character varying(1024),
    CONSTRAINT "user_feedback_issue_type_check" CHECK (
        ("type")::text = ANY (ARRAY[
            'BUG', 'FEATURE_REQUEST', 'USAGE_QUESTION', 'DATA_ISSUE',
            'PERFORMANCE', 'SECURITY', 'OTHER'
        ]::text[])
    ),
    CONSTRAINT "user_feedback_issue_status_check" CHECK (
        ("status")::text = ANY (ARRAY['OPEN', 'IN_PROGRESS', 'RESOLVED', 'CLOSED']::text[])
    ),
    CONSTRAINT "user_feedback_issue_share_mode_check" CHECK (
        ("share_mode")::text = ANY (ARRAY['ORG_ONLY', 'DESCENDANTS_READ']::text[])
    )
);

CREATE UNIQUE INDEX IF NOT EXISTS "uk_user_feedback_issue_number"
    ON "public"."user_feedback_issue" ("issue_number")
    WHERE "deleted" = false;
CREATE INDEX IF NOT EXISTS "idx_user_feedback_issue_org_status_activity"
    ON "public"."user_feedback_issue" ("organization_id", "status", "last_activity_time");
CREATE INDEX IF NOT EXISTS "idx_user_feedback_issue_user_id"
    ON "public"."user_feedback_issue" ("user_id");
CREATE INDEX IF NOT EXISTS "idx_user_feedback_issue_type_status"
    ON "public"."user_feedback_issue" ("type", "status");

CREATE TABLE IF NOT EXISTS "public"."user_feedback_comment" (
    "id" bigserial PRIMARY KEY,
    "created_time" timestamptz,
    "modified_time" timestamptz,
    "deleted" boolean NOT NULL DEFAULT false,
    "issue_id" bigint NOT NULL,
    "author_id" bigint,
    "author_role" character varying(16) NOT NULL,
    "body_markdown" text NOT NULL,
    CONSTRAINT "user_feedback_comment_author_role_check" CHECK (
        ("author_role")::text = ANY (ARRAY['USER', 'OPS']::text[])
    )
);

CREATE INDEX IF NOT EXISTS "idx_user_feedback_comment_issue_created"
    ON "public"."user_feedback_comment" ("issue_id", "created_time");
CREATE INDEX IF NOT EXISTS "idx_user_feedback_comment_author_id"
    ON "public"."user_feedback_comment" ("author_id");

CREATE TABLE IF NOT EXISTS "public"."user_feedback_issue_attachment" (
    "id" bigserial PRIMARY KEY,
    "created_time" timestamptz,
    "modified_time" timestamptz,
    "deleted" boolean NOT NULL DEFAULT false,
    "issue_id" bigint NOT NULL,
    "file_uuid" uuid NOT NULL,
    "usage_type" character varying(32) NOT NULL,
    "sort" integer NOT NULL DEFAULT 0,
    CONSTRAINT "user_feedback_issue_attachment_usage_check" CHECK (
        ("usage_type")::text = ANY (ARRAY['INLINE', 'ATTACHMENT']::text[])
    )
);

CREATE INDEX IF NOT EXISTS "idx_user_feedback_issue_attachment_issue_id"
    ON "public"."user_feedback_issue_attachment" ("issue_id");
CREATE INDEX IF NOT EXISTS "idx_user_feedback_issue_attachment_file_uuid"
    ON "public"."user_feedback_issue_attachment" ("file_uuid");

CREATE TABLE IF NOT EXISTS "public"."user_feedback_comment_attachment" (
    "id" bigserial PRIMARY KEY,
    "created_time" timestamptz,
    "modified_time" timestamptz,
    "deleted" boolean NOT NULL DEFAULT false,
    "comment_id" bigint NOT NULL,
    "file_uuid" uuid NOT NULL,
    "usage_type" character varying(32) NOT NULL,
    "sort" integer NOT NULL DEFAULT 0,
    CONSTRAINT "user_feedback_comment_attachment_usage_check" CHECK (
        ("usage_type")::text = ANY (ARRAY['INLINE', 'ATTACHMENT']::text[])
    )
);

CREATE INDEX IF NOT EXISTS "idx_user_feedback_comment_attachment_comment_id"
    ON "public"."user_feedback_comment_attachment" ("comment_id");
CREATE INDEX IF NOT EXISTS "idx_user_feedback_comment_attachment_file_uuid"
    ON "public"."user_feedback_comment_attachment" ("file_uuid");

INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id")
SELECT 86, NOW(), NOW(), NULL, 11, 'feedback_management', '问题反馈管理', 'MENU', false, 38
WHERE NOT EXISTS (SELECT 1 FROM "public"."privilege" WHERE "id" = 86);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id")
SELECT 87, NOW(), NOW(), NULL, 1, 'feedback_view', '问题反馈查看', 'BUTTON', false, 86
WHERE NOT EXISTS (SELECT 1 FROM "public"."privilege" WHERE "id" = 87);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id")
SELECT 88, NOW(), NOW(), NULL, 2, 'feedback_create', '问题反馈创建', 'BUTTON', false, 86
WHERE NOT EXISTS (SELECT 1 FROM "public"."privilege" WHERE "id" = 88);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id")
SELECT 89, NOW(), NOW(), NULL, 3, 'feedback_comment', '问题反馈追评', 'BUTTON', false, 86
WHERE NOT EXISTS (SELECT 1 FROM "public"."privilege" WHERE "id" = 89);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id")
SELECT 90, NOW(), NOW(), NULL, 4, 'feedback_reply', '问题反馈运维回复', 'BUTTON', false, 86
WHERE NOT EXISTS (SELECT 1 FROM "public"."privilege" WHERE "id" = 90);
INSERT INTO "public"."privilege" ("id", "created_time", "modified_time", "description", "location", "name", "text", "type", "deleted", "parent_privilege_id")
SELECT 91, NOW(), NOW(), NULL, 5, 'feedback_status', '问题反馈状态管理', 'BUTTON', false, 86
WHERE NOT EXISTS (SELECT 1 FROM "public"."privilege" WHERE "id" = 91);

SELECT setval('public.privilege_id_seq', (SELECT COALESCE(MAX(id), 1) FROM "public"."privilege"), true);
SELECT setval('public.menu_id_seq', (SELECT COALESCE(MAX(id), 1) FROM "public"."menu"), true);

INSERT INTO "public"."menu" ("created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids",
                             "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id")
SELECT CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]'::jsonb, '[]'::jsonb,
       '问题与反馈', 'problem_feedback', NULL, 11, 'MENU', true, false, NULL
WHERE NOT EXISTS (SELECT 1 FROM "public"."menu" WHERE name = 'problem_feedback');

UPDATE "public"."menu"
SET label = '问题与反馈', privilege_required = NULL, any_of_privilege_ids = '[]'::jsonb, all_of_privilege_ids = '[]'::jsonb,
    sort = 11, type = 'MENU', visible = true, parent_menu_id = NULL, modified_time = CURRENT_TIMESTAMP
WHERE name = 'problem_feedback' AND deleted = false;

UPDATE "public"."menu"
SET label = '常见问题', privilege_required = NULL, any_of_privilege_ids = '[]'::jsonb, all_of_privilege_ids = '[]'::jsonb,
    sort = 1, type = 'PAGE', visible = true,
    parent_menu_id = (SELECT id FROM "public"."menu" WHERE name = 'problem_feedback' AND deleted = false LIMIT 1),
    modified_time = CURRENT_TIMESTAMP
WHERE name = 'faq_help' AND deleted = false;

INSERT INTO "public"."menu" ("created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids",
                             "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id")
SELECT CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]'::jsonb, '[87,88]'::jsonb,
       '问题反馈', 'feedback_issues', true, 2, 'PAGE', true, false,
       (SELECT id FROM "public"."menu" WHERE name = 'problem_feedback' AND deleted = false LIMIT 1)
WHERE NOT EXISTS (SELECT 1 FROM "public"."menu" WHERE name = 'feedback_issues');

UPDATE "public"."menu"
SET label = '问题反馈', privilege_required = true, any_of_privilege_ids = '[87,88]'::jsonb, all_of_privilege_ids = '[]'::jsonb,
    sort = 2, type = 'PAGE', visible = true,
    parent_menu_id = (SELECT id FROM "public"."menu" WHERE name = 'problem_feedback' AND deleted = false LIMIT 1),
    modified_time = CURRENT_TIMESTAMP
WHERE name = 'feedback_issues' AND deleted = false;

UPDATE "public"."menu"
SET label = '常见问题管理', privilege_required = true, any_of_privilege_ids = '[79,80]'::jsonb, all_of_privilege_ids = '[]'::jsonb,
    sort = 3, type = 'PAGE', visible = true,
    parent_menu_id = (SELECT id FROM "public"."menu" WHERE name = 'problem_feedback' AND deleted = false LIMIT 1),
    modified_time = CURRENT_TIMESTAMP
WHERE name = 'faq_management' AND deleted = false;

INSERT INTO "public"."menu" ("created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids",
                             "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id")
SELECT CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]'::jsonb, '[86,87,90,91]'::jsonb,
       '问题反馈管理', 'feedback_management', true, 4, 'PAGE', true, false,
       (SELECT id FROM "public"."menu" WHERE name = 'problem_feedback' AND deleted = false LIMIT 1)
WHERE NOT EXISTS (SELECT 1 FROM "public"."menu" WHERE name = 'feedback_management');

UPDATE "public"."menu"
SET label = '问题反馈管理', privilege_required = true, any_of_privilege_ids = '[86,87,90,91]'::jsonb, all_of_privilege_ids = '[]'::jsonb,
    sort = 4, type = 'PAGE', visible = true,
    parent_menu_id = (SELECT id FROM "public"."menu" WHERE name = 'problem_feedback' AND deleted = false LIMIT 1),
    modified_time = CURRENT_TIMESTAMP
WHERE name = 'feedback_management' AND deleted = false;

SELECT setval('public.menu_id_seq', (SELECT COALESCE(MAX(id), 1) FROM "public"."menu"), true);

UPDATE "public"."role"
SET "operation_permissions" = jsonb_set(
        COALESCE("operation_permissions", '{}'::jsonb),
        '{feedback}',
        CASE
            WHEN jsonb_typeof("operation_permissions"->'feedback') = 'object'
                THEN "operation_permissions"->'feedback'
            ELSE '{}'::jsonb
        END || '{"view":true,"create":true,"edit":true,"delete":true,"batch":true,"approve":true}'::jsonb,
        true
    ),
    "modified_time" = NOW()
WHERE "preset_code" IN ('PLATFORM_SUPER_ADMIN', 'ORG_OPS_ADMIN')
  AND "deleted" = false;

UPDATE "public"."role"
SET "operation_permissions" = jsonb_set(
        COALESCE("operation_permissions", '{}'::jsonb),
        '{feedback}',
        CASE
            WHEN jsonb_typeof("operation_permissions"->'feedback') = 'object'
                THEN "operation_permissions"->'feedback'
            ELSE '{}'::jsonb
        END || '{"view":true,"create":true,"edit":true}'::jsonb,
        true
    ),
    "modified_time" = NOW()
WHERE "preset_code" = 'ORG_MEMBER'
  AND "deleted" = false;

-- V3.28 帮助中心菜单收敛：管理员与普通用户共用页面
UPDATE "public"."menu"
SET name = 'help_center',
    label = '帮助中心',
    privilege_required = NULL,
    any_of_privilege_ids = '[]'::jsonb,
    all_of_privilege_ids = '[]'::jsonb,
    sort = 11,
    type = 'MENU',
    visible = true,
    deleted = false,
    parent_menu_id = NULL,
    modified_time = CURRENT_TIMESTAMP
WHERE name = 'problem_feedback'
  AND NOT EXISTS (SELECT 1 FROM "public"."menu" WHERE name = 'help_center');

INSERT INTO "public"."menu" ("created_time", "modified_time", "all_of_privilege_ids", "any_of_privilege_ids",
                             "label", "name", "privilege_required", "sort", "type", "visible", "deleted", "parent_menu_id")
SELECT CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, '[]'::jsonb, '[]'::jsonb,
       '帮助中心', 'help_center', NULL, 11, 'MENU', true, false, NULL
WHERE NOT EXISTS (SELECT 1 FROM "public"."menu" WHERE name = 'help_center');

UPDATE "public"."menu"
SET label = '帮助中心', privilege_required = NULL, any_of_privilege_ids = '[]'::jsonb, all_of_privilege_ids = '[]'::jsonb,
    sort = 11, type = 'MENU', visible = true, deleted = false, parent_menu_id = NULL,
    modified_time = CURRENT_TIMESTAMP
WHERE name = 'help_center';

UPDATE "public"."menu"
SET label = '常见问题(FAQ)', privilege_required = NULL, any_of_privilege_ids = '[]'::jsonb, all_of_privilege_ids = '[]'::jsonb,
    sort = 1, type = 'PAGE', visible = true, deleted = false,
    parent_menu_id = (SELECT id FROM "public"."menu" WHERE name = 'help_center' LIMIT 1),
    modified_time = CURRENT_TIMESTAMP
WHERE name = 'faq_help';

UPDATE "public"."menu"
SET label = '用户反馈', privilege_required = true, any_of_privilege_ids = '[87,88]'::jsonb, all_of_privilege_ids = '[]'::jsonb,
    sort = 2, type = 'PAGE', visible = true, deleted = false,
    parent_menu_id = (SELECT id FROM "public"."menu" WHERE name = 'help_center' LIMIT 1),
    modified_time = CURRENT_TIMESTAMP
WHERE name = 'feedback_issues';

UPDATE "public"."menu"
SET visible = false, deleted = true, modified_time = CURRENT_TIMESTAMP
WHERE name IN ('faq_management', 'feedback_management', 'problem_feedback');

SELECT setval('public.menu_id_seq', (SELECT COALESCE(MAX(id), 1) FROM "public"."menu"), true);

--
-- PostgreSQL database dump complete
--

-- \unrestrict BgtApxc5S6foa7wg7YoqeYMve67Zcs5fj4iBbQj9mJc1cwTcel6rTWD409IhVhx

