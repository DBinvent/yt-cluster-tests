-- demo/labac: the rows before the demo's own - one per department the screens show, and one no screen
-- of a department sees but the boss
TRUNCATE docs;
INSERT INTO docs (id, dept, sal, title) VALUES
    (1, 'dept2', 2, 'budget plan'),
    (2, 'dept3', 3, 'audit findings');
