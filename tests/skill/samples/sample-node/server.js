// A tiny dev server for the skill scenarios. The API host is a fictional project fact.
const http = require("node:http");

const api = process.env.ORDERS_API_URL || "https://api.quillmart.example/v2";

http
  .createServer((req, res) => {
    res.end(`sample-node, api ${api}\n`);
  })
  .listen(5173);
