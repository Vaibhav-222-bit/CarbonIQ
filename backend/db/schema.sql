CREATE TABLE IF NOT EXISTS factories (id text PRIMARY KEY,name text NOT NULL,industry text NOT NULL);
CREATE TABLE IF NOT EXISTS users (id text PRIMARY KEY,factory_id text NOT NULL REFERENCES factories(id),email text UNIQUE NOT NULL,password_hash text NOT NULL,role text NOT NULL CHECK(role IN ('admin','sustainability','department')),department text,active boolean NOT NULL DEFAULT true);
CREATE TABLE IF NOT EXISTS factors (id text PRIMARY KEY,factory_id text REFERENCES factories(id),definition jsonb NOT NULL);
CREATE TABLE IF NOT EXISTS activities (id text PRIMARY KEY,factory_id text NOT NULL REFERENCES factories(id),department text NOT NULL,period date NOT NULL,payload jsonb NOT NULL,created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS activity_period ON activities(factory_id,period);
CREATE TABLE IF NOT EXISTS documents (id text PRIMARY KEY,factory_id text NOT NULL REFERENCES factories(id),department text NOT NULL,filename text NOT NULL,sha256 text NOT NULL,content bytea NOT NULL);
CREATE TABLE IF NOT EXISTS projects (id text PRIMARY KEY,factory_id text NOT NULL REFERENCES factories(id),department text NOT NULL,payload jsonb NOT NULL);
CREATE TABLE IF NOT EXISTS reports (id text PRIMARY KEY,factory_id text NOT NULL REFERENCES factories(id),department text NOT NULL,payload jsonb NOT NULL);
CREATE TABLE IF NOT EXISTS credit_assessments (id text PRIMARY KEY,factory_id text NOT NULL REFERENCES factories(id),department text NOT NULL,payload jsonb NOT NULL);
CREATE TABLE IF NOT EXISTS audit (id text PRIMARY KEY,factory_id text NOT NULL REFERENCES factories(id),actor text NOT NULL,action text NOT NULL,resource text NOT NULL,detail jsonb NOT NULL,created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS audit_time ON audit(factory_id,created_at);
CREATE TABLE IF NOT EXISTS auth_sessions (id text PRIMARY KEY,user_id text NOT NULL REFERENCES users(id),expires_at timestamptz NOT NULL);
CREATE INDEX IF NOT EXISTS auth_sessions_user ON auth_sessions(user_id);
CREATE TABLE IF NOT EXISTS auth_attempts (key text PRIMARY KEY,attempts integer NOT NULL,window_end timestamptz NOT NULL);

