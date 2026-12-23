//! Loopback-only, ephemeral WebDAV for --mock-webdav and integration tests.
use std::{
    collections::HashMap,
    sync::{Arc, Mutex},
    thread,
};
use tiny_http::{Header, Request, Response, Server};

pub struct MockWebDav {
    pub url: String,
    server: Arc<Server>,
    #[cfg(test)]
    state: Arc<Mutex<State>>,
}

#[derive(Default)]
struct State {
    files: HashMap<String, (String, Vec<u8>)>,
    revision: u64,
    #[cfg(test)]
    requests: Vec<(String, String, String, String)>,
    #[cfg(test)]
    next: std::collections::VecDeque<(String, u16, Option<Vec<u8>>)>,
}

impl MockWebDav {
    pub fn start() -> Result<Self, String> {
        let server = Arc::new(Server::http("127.0.0.1:0").map_err(|_| "MOCK_BIND")?);
        let url = format!("http://{}/dav/", server.server_addr());
        let state = Arc::new(Mutex::new(State::default()));
        let listener = server.clone();
        let data = state.clone();
        thread::spawn(move || {
            while let Ok(mut req) = listener.recv() {
                let response = data.lock().unwrap().handle(&mut req);
                let _ = req.respond(response);
            }
        });
        Ok(Self {
            url,
            server,
            #[cfg(test)]
            state,
        })
    }

    #[cfg(test)]
    pub(crate) fn seed(&self, path: &str, body: Vec<u8>) {
        self.state.lock().unwrap().put(path, body);
    }

    #[cfg(test)]
    pub(crate) fn body(&self, path: &str) -> Vec<u8> {
        self.state.lock().unwrap().files[path].1.clone()
    }

    #[cfg(test)]
    pub(crate) fn requests(&self) -> Vec<(String, String, String, String)> {
        self.state.lock().unwrap().requests.clone()
    }

    #[cfg(test)]
    pub(crate) fn force(&self, method: &str, status: u16, replacement: Option<Vec<u8>>) {
        self.state
            .lock()
            .unwrap()
            .next
            .push_back((method.into(), status, replacement));
    }
}

impl Drop for MockWebDav {
    fn drop(&mut self) {
        self.server.unblock();
    }
}

fn header(req: &Request, name: &'static str) -> String {
    req.headers()
        .iter()
        .find(|h| h.field.equiv(name))
        .map(|h| h.value.as_str().to_owned())
        .unwrap_or_default()
}

type Reply = Response<std::io::Cursor<Vec<u8>>>;
fn reply(status: u16, body: Vec<u8>, tag: &str) -> Reply {
    let mut r = Response::from_data(body).with_status_code(status);
    if !tag.is_empty() {
        r.add_header(Header::from_bytes("ETag", tag).unwrap());
    }
    r
}

impl State {
    fn put(&mut self, path: &str, bytes: Vec<u8>) -> String {
        self.revision += 1;
        let etag = format!("\"{}\"", self.revision);
        self.files.insert(path.to_owned(), (etag.clone(), bytes));
        etag
    }

    fn handle(&mut self, req: &mut Request) -> Reply {
        use std::io::Read;
        let mut bytes = Vec::new();
        let max = 64 * 1024 * 1024;
        if req
            .as_reader()
            .take(max + 1)
            .read_to_end(&mut bytes)
            .is_err()
            || bytes.len() as u64 > max
        {
            return reply(413, vec![], "");
        }
        let path = req.url();
        let method = req.method().as_str();
        let condition = header(req, "If-Match");
        let validator = header(req, "If-None-Match");
        #[cfg(test)]
        {
            self.requests.push((
                method.into(),
                path.into(),
                condition.clone(),
                validator.clone(),
            ));
            if let Some((_, status, body)) = self.next.pop_front_if(|f| f.0 == method) {
                if let Some(body) = body {
                    self.put(path, body);
                }
                // A scripted 200 represents a server that only supplies a weak
                // validator on the conflict re-read. Return the real peer body.
                if method == "GET" && status == 200 {
                    let (tag, body) = &self.files[path];
                    return reply(200, body.clone(), &format!("W/{tag}"));
                }
                let mut r = reply(status, vec![], "");
                if status == 429 {
                    r.add_header(Header::from_bytes("Retry-After", "0").unwrap());
                }
                if status == 302 {
                    r.add_header(Header::from_bytes("Location", "/redirect").unwrap());
                }
                return r;
            }
        }
        let file = self.files.get(path);
        match method {
            "PROPFIND" if header(req, "Depth") == "0" && bytes.ends_with(b"</d:propfind>") => {
                reply(207, vec![], "")
            }
            "MKCOL" => reply(201, vec![], ""),
            "GET" => match file {
                None => reply(404, vec![], ""),
                Some((tag, _)) if validator == *tag => reply(304, vec![], tag),
                Some((tag, body)) => reply(200, body.clone(), tag),
            },
            "PUT" => {
                if (!condition.is_empty() && file.map(|f| &f.0) != Some(&condition))
                    || (validator == "*" && file.is_some())
                {
                    return reply(412, vec![], "");
                }
                reply(201, vec![], &self.put(path, bytes))
            }
            _ => reply(405, vec![], ""),
        }
    }
}
