module Indus
  # A closed inclusion hook whose only effect is extending its supplied class.
  # Names are left as AST constants so lexical namespace resolution stays shared.
  module ModuleHooks
    def self.extensions(hook)
      return unless hook.is_a?(Prism::DefNode) && hook.name == :included && hook.receiver.is_a?(Prism::SelfNode)
      params = hook.parameters
      return unless params && params.requireds.size == 1 && params.requireds.first.is_a?(Prism::RequiredParameterNode)
      return unless params.optionals.empty? && params.posts.empty? && params.keywords.empty? && !params.rest && !params.keyword_rest && !params.block
      return unless hook.body.is_a?(Prism::StatementsNode) && !hook.body.body.empty?
      base = params.requireds.first.name
      extensions = hook.body.body.map do |statement|
        return unless statement.is_a?(Prism::CallNode) && statement.name == :extend && !statement.block
        return unless statement.receiver.is_a?(Prism::LocalVariableReadNode) && statement.receiver.name == base
        arguments = statement.arguments&.arguments
        return unless arguments&.size == 1 && (arguments.first.is_a?(Prism::ConstantReadNode) || arguments.first.is_a?(Prism::ConstantPathNode))
        arguments.first
      end
      extensions
    end
  end
end
