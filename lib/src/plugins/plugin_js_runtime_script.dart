const pluginJsRuntimeScript = r'''
class HtmlElement {
  constructor(documentId, elementId) {
    this._documentId = documentId;
    this._elementId = elementId;
  }

  get text() {
    return __solaraHost({
      op: "html_text",
      documentId: this._documentId,
      elementId: this._elementId,
    });
  }

  get innerHTML() {
    return __solaraHost({
      op: "html_inner_html",
      documentId: this._documentId,
      elementId: this._elementId,
    });
  }

  get attributes() {
    return __solaraHost({
      op: "html_attributes",
      documentId: this._documentId,
      elementId: this._elementId,
    });
  }

  attr(name) {
    const attributes = this.attributes || {};
    return attributes[String(name)];
  }

  get tagName() {
    return __solaraHost({
      op: "html_tag_name",
      documentId: this._documentId,
      elementId: this._elementId,
    });
  }

  get id() {
    return this.attr("id") || "";
  }

  get classes() {
    const className = this.attr("class") || "";
    return className.split(/\s+/).filter((item) => item.length > 0);
  }

  querySelector(selector) {
    const id = __solaraHost({
      op: "html_query",
      documentId: this._documentId,
      elementId: this._elementId,
      selector,
    });
    return id === null ? null : new HtmlElement(this._documentId, id);
  }

  querySelectorAll(selector) {
    const ids = __solaraHost({
      op: "html_query_all",
      documentId: this._documentId,
      elementId: this._elementId,
      selector,
    });
    return ids.map((id) => new HtmlElement(this._documentId, id));
  }

  get children() {
    const ids = __solaraHost({
      op: "html_children",
      documentId: this._documentId,
      elementId: this._elementId,
    });
    return ids.map((id) => new HtmlElement(this._documentId, id));
  }

  get parentElement() {
    const id = __solaraHost({
      op: "html_parent",
      documentId: this._documentId,
      elementId: this._elementId,
    });
    return id === null ? null : new HtmlElement(this._documentId, id);
  }

  get nextElementSibling() {
    const id = __solaraHost({
      op: "html_next",
      documentId: this._documentId,
      elementId: this._elementId,
    });
    return id === null ? null : new HtmlElement(this._documentId, id);
  }

  get previousElementSibling() {
    const id = __solaraHost({
      op: "html_previous",
      documentId: this._documentId,
      elementId: this._elementId,
    });
    return id === null ? null : new HtmlElement(this._documentId, id);
  }
}

class HtmlDocument {
  constructor(html) {
    this._documentId = __solaraHost({
      op: "html_parse",
      html: String(html),
    });
  }

  querySelector(selector) {
    const id = __solaraHost({
      op: "html_query",
      documentId: this._documentId,
      selector,
    });
    return id === null ? null : new HtmlElement(this._documentId, id);
  }

  querySelectorAll(selector) {
    const ids = __solaraHost({
      op: "html_query_all",
      documentId: this._documentId,
      selector,
    });
    return ids.map((id) => new HtmlElement(this._documentId, id));
  }

  getElementById(id) {
    const elementId = __solaraHost({
      op: "html_get_by_id",
      documentId: this._documentId,
      id,
    });
    return elementId === null
      ? null
      : new HtmlElement(this._documentId, elementId);
  }

  get root() {
    const id = __solaraHost({
      op: "html_root",
      documentId: this._documentId,
    });
    return id === null ? null : new HtmlElement(this._documentId, id);
  }

  dispose() {
    __solaraHost({
      op: "html_dispose",
      documentId: this._documentId,
    });
  }
}

function __toByteArray(value) {
  if (value instanceof ArrayBuffer) {
    return Array.from(new Uint8Array(value));
  }
  if (ArrayBuffer.isView(value)) {
    return Array.from(new Uint8Array(value.buffer, value.byteOffset, value.byteLength));
  }
  return value;
}

const Host = {
  http(request) {
    if (typeof request === "string") {
      request = { url: request };
    }
    request = Object.assign({}, request);
    if (request.body !== undefined && request.data === undefined) {
      request.data = request.body;
    }
    if (request.body !== undefined) {
      delete request.body;
    }
    return __solaraHost({ op: "http", request });
  },

  html(html) {
    return new HtmlDocument(html);
  },

  cookie: {
    get(url) {
      return __solaraHost({ op: "cookie_get", url: String(url) });
    },
    set(url, cookies) {
      return __solaraHost({
        op: "cookie_set",
        url: String(url),
        cookies: Array.isArray(cookies) ? cookies : [cookies],
      });
    },
    delete(url) {
      return __solaraHost({ op: "cookie_delete", url: String(url) });
    },
    clear() {
      return __solaraHost({ op: "cookie_clear" });
    },
  },

  crypto: {
    digest(algorithm, input, format) {
      return __solaraHost({
        op: "crypto_digest",
        algorithm: String(algorithm).toLowerCase(),
        input: __toByteArray(input),
        format: format || "hex",
      });
    },
    md5(input, format) {
      return Host.crypto.digest("md5", input, format);
    },
    sha1(input, format) {
      return Host.crypto.digest("sha1", input, format);
    },
    sha256(input, format) {
      return Host.crypto.digest("sha256", input, format);
    },
    sha512(input, format) {
      return Host.crypto.digest("sha512", input, format);
    },
    hmac(algorithm, key, input, format) {
      return __solaraHost({
        op: "crypto_hmac",
        algorithm: String(algorithm).toLowerCase(),
        key: __toByteArray(key),
        input: __toByteArray(input),
        format: format || "hex",
      });
    },
    base64Encode(input) {
      return __solaraHost({
        op: "crypto_base64_encode",
        input: __toByteArray(input),
      });
    },
    base64Decode(input, asText) {
      return __solaraHost({
        op: "crypto_base64_decode",
        input: String(input),
        asText: asText === true,
      });
    },
    aes(mode, encrypt, key, iv, input, format) {
      return __solaraHost({
        op: "crypto_aes",
        mode: String(mode).toLowerCase(),
        encrypt: encrypt === true,
        key: __toByteArray(key),
        iv: __toByteArray(iv),
        input: __toByteArray(input),
        format: format || "hex",
      });
    },
  },

  kv: {
    get(key, fallback) {
      return __solaraHost({ op: "kv_get", key: String(key), fallback });
    },
    set(key, value) {
      return __solaraHost({ op: "kv_set", key: String(key), value });
    },
    delete(key) {
      return __solaraHost({ op: "kv_delete", key: String(key) });
    },
    keys() {
      return __solaraHost({ op: "kv_keys" });
    },
  },

  log(message) {
    return __solaraHost({ op: "log", message: String(message) });
  },

  bridge: {
    ytDlp(target) {
      return __solaraHost({
        op: "bridge_ytdlp",
        target: String(target),
      });
    },
  },
};

const Solara = {
  sources: {},

  registerSource(definition) {
    if (!definition || typeof definition !== "object") {
      throw new Error("registerSource expects an object");
    }
    const key = String(
      definition.key || definition.id || definition.sourceKey || "",
    ).trim();
    if (!key) {
      throw new Error("Video source key is required");
    }
    definition.key = key;
    this.sources[key] = definition;
    return definition;
  },

  __keys() {
    return Object.keys(this.sources);
  },

  __manifest(key) {
    const source = this.sources[key];
    if (!source) {
      return null;
    }
    return {
      key,
      name: source.name || source.title || key,
      version: source.version || "",
      explore: source.explore || source.exploreConfigs || [],
      categories:
        source.categories || source.category || source.categoryConfigs || [],
    };
  },

  async __call(key, method, args) {
    const source = this.sources[key];
    if (!source) {
      throw new Error("Unknown plugin source: " + key);
    }
    const handler =
      typeof source[method] === "function"
        ? source[method]
        : source.api && typeof source.api[method] === "function"
          ? source.api[method]
          : null;
    if (!handler) {
      return null;
    }
    return await handler.apply(source, args || []);
  },
};

globalThis.Host = Host;
globalThis.Solara = Solara;
globalThis.registerVideoSource = Solara.registerSource.bind(Solara);
''';
