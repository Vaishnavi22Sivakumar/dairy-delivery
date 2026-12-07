const config = require('./config');
const { createApp } = require('./app');

createApp().listen(config.port, () => {
  console.log(`Dairy backend listening on :${config.port}`);
});
