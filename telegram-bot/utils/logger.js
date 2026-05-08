const chalk = require('chalk');
const config = require('../config');

class Logger {
  constructor() {
    this.debug = config.logging.debug;
  }

  info(message) {
    console.log(chalk.blue(`[INFO] ${new Date().toLocaleString()}: ${message}`));
  }

  success(message) {
    console.log(chalk.green(`[SUCCESS] ${new Date().toLocaleString()}: ${message}`));
  }

  warning(message) {
    console.log(chalk.yellow(`[WARNING] ${new Date().toLocaleString()}: ${message}`));
  }

  error(message, error = null) {
    console.log(chalk.red(`[ERROR] ${new Date().toLocaleString()}: ${message}`));
    if (error && this.debug) {
      console.log(chalk.red(error.stack));
    }
  }

  debug(message) {
    if (this.debug) {
      console.log(chalk.gray(`[DEBUG] ${new Date().toLocaleString()}: ${message}`));
    }
  }

  separator() {
    console.log(chalk.gray('─'.repeat(60)));
  }
}

module.exports = new Logger();
